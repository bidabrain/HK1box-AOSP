#!/system/bin/sh
# HK1 Box desktop setup, run as root by init after boot_completed (init.hk1box.rc).
# Every boot: re-assert the settings Smart Dock needs (appops can be lost on a framework
# crash before they are written) and the home app of the current mode (TV or desktop).
DOCK=cu.axel.smartdock
log() { /system/bin/log -t hk1_setup "$*"; }

# Desktop or TV mode (persist.sys.hk1.tv=1, chosen with the "切换模式" app, which reboots).
# TV mode: FLauncher home, no dock, no freeform windows (apps open fullscreen), and the
# framework drops the navigation bar. Desktop mode: Smart Dock and freeform windows.
# TV mode is the default (init.hk1box.rc sets persist.sys.hk1.tv=1 when it is unset).
TV=$(getprop persist.sys.hk1.tv)
FLAUNCHER=me.efesser.flauncher
PRE=/product/hk1/preinstall
# (on the first boot FLauncher is not installed yet: it comes from $PRE further down)
if [ "$TV" = 1 ] && ! pm path "$FLAUNCHER" >/dev/null 2>&1 && [ ! -f "$PRE/FLauncher.pkg" ]; then
  log "TV mode without FLauncher: back to desktop mode"
  setprop persist.sys.hk1.tv 0
  TV=0
  cmd role add-role-holder android.app.role.HOME "$DOCK" 0
fi

# Desktop windowing
if [ "$TV" = 1 ]; then
  settings put global enable_freeform_support 0
else
  settings put global enable_freeform_support 1
fi
settings put global force_resizable_activities 1
settings put global enable_non_resizable_multi_window 1
wm set-ignore-orientation-request true

# TV box: no lock screen, screen never turns off by itself
locksettings set-disabled true
settings put system screen_off_timeout 2147483647

# Keep the HDMI refresh rate fixed: the display reports 50 Hz as an "alternative" rate of
# 60 Hz, so the framework took 60 -> 50 Hz for 25/50 fps video as seamless, but on HDMI the
# TV resyncs and the picture goes black for a second or two. 0 = never switch.
settings put secure match_content_frame_rate 0

# Mains-powered, no battery: the health HAL reports "no power source, level 0", so SystemUI
# showed a critical (red, flashing) battery state. Report AC power and a full level instead
# (until "dumpsys battery reset"), and keep the debug build's StrictMode screen flash off.
# Never "set present 1": with a battery "present" at level 0 BatteryService shuts the box down
# (it did, before the level was raised); battery-less (present 0) it never does.
dumpsys battery set ac 1
dumpsys battery set level 100
dumpsys battery set status 5
setprop persist.sys.strictmode.visual 0
# TV box: no battery icon in the status bar (rotate: the stock hidden icon)
settings put secure icon_blacklist rotate,battery

if pm path "$DOCK" >/dev/null 2>&1; then
  appops set "$DOCK" SYSTEM_ALERT_WINDOW allow
  appops set "$DOCK" WRITE_SETTINGS allow
  appops set "$DOCK" GET_USAGE_STATS allow
  appops write-settings
  pm grant "$DOCK" android.permission.WRITE_SECURE_SETTINGS
  cmd notification allow_listener "$DOCK/.services.NotificationService"
  svc="$DOCK/.services.DockService"
  cur=$(settings get secure enabled_accessibility_services)
  if [ "$TV" = 1 ]; then
    # The dock is an accessibility service: stop it in TV mode.
    new=""
    for s in $(echo "$cur" | tr ':' ' '); do
      [ "$s" = "$svc" ] || [ "$s" = null ] || new="${new:+$new:}$s"
    done
    if [ -z "$new" ]; then
      settings delete secure enabled_accessibility_services >/dev/null
    elif [ "$new" != "$cur" ]; then
      settings put secure enabled_accessibility_services "$new"
    fi
  else
    case "$cur" in
      *"$svc"*) ;;
      ""|null) settings put secure enabled_accessibility_services "$svc" ;;
      *) settings put secure enabled_accessibility_services "$cur:$svc" ;;
    esac
    settings put secure accessibility_enabled 1
  fi

  # Launcher3 must stay enabled: it provides the Recents screen (its taskbar is turned off
  # by ro.hk1.desktop). Builds before 2026-12-02 disabled it; undo that.
  pm enable com.android.launcher3 >/dev/null 2>&1
fi

# First boot only: install the bundled apps (browser, Chinese input) as normal user apps,
# so they can be updated or uninstalled later.
FCITX=org.fcitx.fcitx5.android
BBCAST=com.bbcast.tv
if [ "$(getprop persist.hk1.preinstall_done)" != 1 ]; then
  # The build refuses *.apk in PRODUCT_COPY_FILES, so they ship as *.pkg; stream them in.
  for apk in "$PRE"/*.pkg; do
    [ -f "$apk" ] || continue
    log "installing $apk"
    pm install -r -S "$(stat -c %s "$apk")" < "$apk" >/dev/null 2>&1 || log "install failed: $apk"
    # (counts for the "added app" step below too, so it is not installed a second time)
    n=${apk##*/}; setprop "persist.hk1.pre.$(echo "${n%.pkg}" | tr 'A-Z' 'a-z')" 1
  done
  if pm path "$FCITX" >/dev/null 2>&1; then
    ime enable "$FCITX/.input.FcitxInputMethodService"
    ime set "$FCITX/.input.FcitxInputMethodService"
    # Enable Pinyin (Fcitx5 ships it, but only enables the English keyboard by default).
    uid=$(pm list packages -U "$FCITX" | sed -n "s/^package:$FCITX uid://p")
    dir=/data/media/0/Android/data/$FCITX/files/config
    if [ -n "$uid" ] && [ ! -f "$dir/profile" ]; then
      mkdir -p "$dir"
      cat > "$dir/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=pinyin

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=pinyin
Layout=

[GroupOrder]
0=Default
EOF
      a=$((uid % 100000 - 10000))
      ctx="u:object_r:media_rw_data_file:s0:c$((a & 255)),c$((256 + (a >> 8 & 255))),c512,c768"
      top=/data/media/0/Android/data/$FCITX
      chown -R "$uid:1078" "$top"
      find "$top" -type d -exec chmod 2770 {} +
      chmod 0660 "$dir/profile"
      chcon -R "$ctx" "$top"
    fi
  fi
  # BB Cast: the default keyboard (Pinyin typed with the remote's D-pad; Fcitx5's keyboard is
  # made for touch). Fcitx5 stays enabled as the alternative.
  if pm path "$BBCAST" >/dev/null 2>&1; then
    ime enable "$BBCAST/.BbIme"
    ime set "$BBCAST/.BbIme"
  fi
  # Fennec: seed its profile with the HK1 settings (hardware video, compositor) and skip the
  # first-run screens, before it is ever started. GeckoView picks up profiles.ini as is.
  FENNEC=org.mozilla.fennec_fdroid
  FSRC=/product/hk1/fennec
  fdir=/data/data/$FENNEC
  if pm path "$FENNEC" >/dev/null 2>&1 && [ -d "$fdir" ] && [ ! -e "$fdir/files/mozilla" ]; then
    owner=$(stat -c %u:%g "$fdir")
    ctx=$(stat -c %C "$fdir")
    mkdir -p "$fdir/files/mozilla/hk1.default" "$fdir/shared_prefs"
    printf '[General]\nStartWithLastProfile=1\nVersion=2\n\n[Profile0]\nName=default\nIsRelative=1\nPath=hk1.default\nDefault=1\n' \
      > "$fdir/files/mozilla/profiles.ini"
    cp "$FSRC/user.js" "$fdir/files/mozilla/hk1.default/user.js"
    cp "$FSRC/fenix_preferences.xml" "$FSRC/fenix.onboarding.xml" "$fdir/shared_prefs/"
    # Settings Fennec keeps in DataStore: "Always request desktop site" off (desktop_browsing_key_2
    # = false), so sites, YouTube included, serve their faster mobile pages.
    mkdir -p "$fdir/files/datastore"
    cp "$FSRC/fenix_preferences.preferences_pb" "$fdir/files/datastore/"
    chmod 0600 "$fdir/files/datastore/fenix_preferences.preferences_pb"
    chown -R "$owner" "$fdir/files" "$fdir/shared_prefs"
    chmod 0771 "$fdir/files" "$fdir/shared_prefs"
    chmod 0700 "$fdir/files/mozilla" "$fdir/files/mozilla/hk1.default"
    chmod 0600 "$fdir/files/mozilla/profiles.ini" "$fdir/files/mozilla/hk1.default/user.js" \
      "$fdir"/shared_prefs/*.xml
    chcon -R "$ctx" "$fdir/files" "$fdir/shared_prefs"
    cmd role add-role-holder android.app.role.BROWSER "$FENNEC" >/dev/null 2>&1
    log "first boot: Fennec profile seeded"
  fi
  setprop persist.hk1.preinstall_done 1
  log "first boot: bundled apps installed"
fi

# Bundled apps added to the ROM after a box was set up (the first-boot install above has
# already run there): install each once, so an update brings them in; later uninstalls stick.
for name in FLauncher; do
  key=persist.hk1.pre.$(echo "$name" | tr 'A-Z' 'a-z')
  [ "$(getprop "$key")" = 1 ] && continue
  apk="$PRE/$name.pkg"
  if [ -f "$apk" ]; then
    log "installing added app $apk"
    pm install -r -S "$(stat -c %s "$apk")" < "$apk" >/dev/null 2>&1 || log "install failed: $apk"
  fi
  setprop "$key" 1
done

# Every boot (after the bundled apps are in): the home app of the mode, FLauncher in TV mode
# (the default), Smart Dock in desktop mode. As the preferred HOME activity: a home role
# change alone (what the mode switch app does) loses to a preferred activity set earlier.
if [ "$TV" = 1 ] && ! pm path "$FLAUNCHER" >/dev/null 2>&1; then
  log "FLauncher is missing: desktop mode"
  setprop persist.sys.hk1.tv 0   # the framework follows at the next boot
  TV=0
fi
if [ "$TV" = 1 ]; then
  home="$FLAUNCHER/.MainActivity"
else
  home="$DOCK/.activities.LauncherActivity"
fi
cmd package set-home-activity "$home" >/dev/null && log "home is $home"
# First boot: Provision waits for this before it leaves (no "choose a home app" dialog).
settings put global hk1_home_ready 1
setprop persist.hk1.setup_done 1

# FLauncher's app rows (its own database, created on its first start):
#  - once: hide entries that make no sense there, through FLauncher's own "hidden" flag (they
#    can be unhidden in FLauncher's settings): FLauncher itself (its one activity is both HOME
#    and LEANBACK_LAUNCHER), Smart Dock (the desktop-mode home), WebView Browser Tester, and
#    the phone-style apps of no use on a TV: Contacts, Calendar, Clock, Search, Gallery, Fcitx5's
#    settings app (the Pinyin keyboard itself works without it).
#  - apps it lists in no row (installed after its first start) are put into a row by
#    hk1_flrows.sh, started at the end.
db=/data/data/$FLAUNCHER/app_flutter/db.sqlite
fl_listed() {
  [ -n "$(sqlite3 "$db" "SELECT 1 FROM apps WHERE package_name = '$FLAUNCHER';" 2>/dev/null)" ]
}
# First boot in TV mode: FLauncher was installed just above, after the boot opened Smart Dock or
# the home chooser. Bring it up and wait (up to a minute) until it has listed the apps, so the
# rows below are fixed on this boot already.
if [ "$TV" = 1 ] && [ "$(getprop persist.hk1.flauncher_selfhide)" != 1 ]; then
  am start -W -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null 2>&1
  i=0
  while [ $i -lt 30 ] && ! fl_listed; do sleep 2; i=$((i + 1)); done
  sleep 2   # let it finish writing the whole list
fi
if [ -f "$db" ]; then
  sql=""
  [ "$(getprop persist.hk1.flauncher_selfhide)" = 1 ] || sql="UPDATE apps SET hidden = 1
    WHERE package_name IN ('$FLAUNCHER', '$DOCK', 'org.chromium.webview_shell',
      'com.android.contacts', 'com.android.calendar', 'com.android.deskclock',
      'com.android.quicksearchbox', 'org.fcitx.fcitx5.android', 'com.android.gallery3d')
      AND hidden = 0;"
  [ -n "$sql" ] && n=$(sqlite3 "$db" "$sql SELECT total_changes();" 2>/dev/null) || n=""
  if [ -n "$n" ] && [ "$n" -ge 1 ]; then
    # sqlite3 runs as root: give journal files it may have created back to the app
    chown "$(stat -c %u:%g "$db")" "$db"*
    chcon "$(stat -c %C "$db")" "$db"*
    am force-stop "$FLAUNCHER"   # reloads its rows; HOME restarts it in TV mode
    log "FLauncher: $n app row change(s)"
  fi
  # the hide step counts as done once FLauncher has listed those apps at all
  fl_listed && setprop persist.hk1.flauncher_selfhide 1
fi
start hk1_flrows
log "done"
