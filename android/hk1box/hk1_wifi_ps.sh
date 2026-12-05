#!/system/bin/sh
# HK1 Box: keep Wi-Fi power save off. The box runs on mains power, and power save makes the
# AP6335 doze between packets (extra latency on every request). The framework turns power save
# back on after connecting and on screen changes, so check every 30 s.
while true; do
  if iw dev wlan0 get power_save 2>/dev/null | grep -q ': on'; then
    iw dev wlan0 set power_save off && /system/bin/log -t hk1_wifi_ps "power save off"
  fi
  sleep 30
done
