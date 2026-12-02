#!/system/bin/sh
# HK1 Box desktop setup, run as root by init after boot_completed (init.hk1box.rc).
# Every boot: re-assert the settings Smart Dock needs (appops can be lost on a framework
# crash before they are written). First boot only: make Smart Dock the home app.
DOCK=cu.axel.smartdock
log() { /system/bin/log -t hk1_setup "$*"; }

# Desktop windowing
settings put global enable_freeform_support 1
settings put global force_resizable_activities 1
settings put global enable_non_resizable_multi_window 1
wm set-ignore-orientation-request true

# TV box: no lock screen, screen never turns off by itself
locksettings set-disabled true
settings put system screen_off_timeout 2147483647

if pm path "$DOCK" >/dev/null 2>&1; then
  appops set "$DOCK" SYSTEM_ALERT_WINDOW allow
  appops set "$DOCK" WRITE_SETTINGS allow
  appops set "$DOCK" GET_USAGE_STATS allow
  appops write-settings
  pm grant "$DOCK" android.permission.WRITE_SECURE_SETTINGS
  cmd notification allow_listener "$DOCK/.services.NotificationService"
  svc="$DOCK/.services.DockService"
  cur=$(settings get secure enabled_accessibility_services)
  case "$cur" in
    *"$svc"*) ;;
    ""|null) settings put secure enabled_accessibility_services "$svc" ;;
    *) settings put secure enabled_accessibility_services "$cur:$svc" ;;
  esac
  settings put secure accessibility_enabled 1

  # Launcher3 must stay enabled: it provides the Recents screen (its taskbar is turned off
  # by ro.hk1.desktop). Builds before 2026-12-02 disabled it; undo that.
  pm enable com.android.launcher3 >/dev/null 2>&1

  if [ "$(getprop persist.hk1.setup_done)" != 1 ]; then
    cmd package set-home-activity "$DOCK/.activities.LauncherActivity"
    setprop persist.hk1.setup_done 1
    log "first boot: Smart Dock set as home"
  fi
fi
log "done"
