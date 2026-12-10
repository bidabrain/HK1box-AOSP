#!/system/bin/sh
# HK1 Box: put newly installed apps into FLauncher's rows. Run as root by init (started by
# hk1_setup.sh once it is done), for as long as the box is up.
# FLauncher sorts apps into its "TV Applications" / "Non-TV Applications" rows only when it
# sets up its database on its first start; an app installed later is listed (table "apps")
# but in no row, so it never shows on the home screen. This adds each such app once to the
# row FLauncher would have picked (TV if it has a LEANBACK_LAUNCHER activity) and restarts
# FLauncher so it reloads its rows. Apps the user hid, or took out of a row later, are left
# alone: a package is handled once (list in $SEEN), until it is uninstalled.
FL=me.efesser.flauncher
DIR=/data/data/$FL/app_flutter
db=$DIR/db.sqlite
SEEN=/data/vendor/hk1/flrows.seen
GRID=/data/vendor/hk1/flgrid.done
log() { /system/bin/log -t hk1_flrows "$*"; }
mkdir -p /data/vendor/hk1
[ -f "$SEEN" ] || : > "$SEEN"

fl_pass() {
  # apps FLauncher listed, not hidden, in no row
  loose=$(sqlite3 "$db" "SELECT package_name FROM apps WHERE hidden = 0 AND package_name != '$FL'
    AND package_name NOT IN (SELECT app_package_name FROM apps_categories);" 2>/dev/null) || return
  listed=$(sqlite3 "$db" "SELECT package_name FROM apps;" 2>/dev/null) || return
  sql=""
  added=""
  for p in $loose; do
    grep -qx "$p" "$SEEN" && continue
    if cmd package query-activities --brief -a android.intent.action.MAIN \
         -c android.intent.category.LEANBACK_LAUNCHER "$p" 2>/dev/null | grep -q "^ *$p/"; then
      row="TV Applications"
    else
      row="Non-TV Applications"
    fi
    sql="$sql INSERT INTO apps_categories (category_id, app_package_name, \"order\")
      SELECT c.id, '$p', (SELECT IFNULL(MAX(\"order\"), -1) + 1 FROM apps_categories
                          WHERE category_id = c.id)
      FROM categories c WHERE c.name = '$row' LIMIT 1;"
    added="$added $p"
  done
  # the handled list: still-listed packages only (an uninstalled app counts as new again)
  { cat "$SEEN"; for p in $added; do echo "$p"; done; } | while read -r p; do
    case " $(echo $listed) " in *" $p "*) echo "$p" ;; esac
  done | sort -u > "$SEEN.new" && mv "$SEEN.new" "$SEEN"
  # Once, after FLauncher created its rows: show them as grids (all apps in view at once,
  # 6 per line) instead of single side-scrolling rows. The user can change it back in
  # FLauncher's settings; it is not set again.
  grid=0
  if [ ! -f "$GRID" ] && sqlite3 "$db" "SELECT 1 FROM categories LIMIT 1;" 2>/dev/null | grep -q 1; then
    sql="$sql UPDATE categories SET type = 1;"
    grid=1
  fi
  [ -n "$sql" ] || return
  n=$(sqlite3 "$db" "$sql SELECT total_changes();" 2>/dev/null)
  [ -n "$n" ] && [ "$n" -ge 1 ] || return
  [ "$grid" = 1 ] && : > "$GRID"
  # sqlite3 runs as root: give journal files it may have created back to the app
  chown "$(stat -c %u:%g "$db")" "$db"*
  chcon "$(stat -c %C "$db")" "$db"*
  top=$(dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity)
  am force-stop "$FL"   # it reads its rows only when it starts
  case "$top" in *"$FL/"*)
    am start -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null 2>&1 ;;
  esac
  log "added to rows:$added"
}

# FLauncher writes its database when it lists a new app: check after each write (polled, as
# inotify on the app's directory reports nothing here; nanosecond times, one stat per 5 s).
sig() { stat -c %y "$db" "$db-wal" 2>/dev/null; }
fl_pass
last=$(sig)
while :; do
  sleep 5
  now=$(sig)
  [ -n "$now" ] && [ "$now" != "$last" ] || continue
  sleep 2   # let it finish writing
  fl_pass
  last=$(sig)   # (including our own write)
done
