# 盒子上的 App 清理记录

2026-11-29，在平板固件（`slimBOXtv AOSP 9.20 tablet-mod`）上通过 ADB 执行。

## 已卸载：SlimBOX 预装的第三方 App（`pm uninstall`）
SmartTube（`org.smarttube.stable`）、KinoTrend（`ru.tiardev.kinotrend`）、Zona（`mobi.zona`）、TorrServe MatriX（`ru.yourok.torrserve`）、PRISMA（`top.rootu.prisma`）、FMPLAY（`ru.fmplay`）、Aptoide TV（`cm.aptoidetv.pt`）、Vimu（`net.gtvbox.videoplayer`）、AirReceiver（`com.softmedia.receiver`）、Sound Amplifier（`ru.soundamplifier`）、PowerMenu（`ru.littlevictor.powermenu`）

这些是 SlimBOX 首次开机时装进 `/data` 的。重新刷机或恢复出厂设置后会再出现。

保留的第三方 App：X-plore（文件管理）、Via（浏览器）、AlphaBackup、微信 8.0.42（32 位）

## 已为当前用户移除：TV 系统组件（`pm uninstall -k --user 0`，可恢复）
`com.google.android.katniss`、`com.google.android.tv.remote.service`、`com.google.android.tungsten.setupwraith`、`com.neilturner.aerialviews`、`com.google.android.backdrop`、`com.droidlogic.miracast`、`com.droidlogic.mediacenter`、`com.yxt.memoryclean`、`com.waterdaaan.cpufloat`、`name.boyle.chris.keytest`、`com.ugoos.suggestions`、`slim.box.tv.customizer`、`org.liskovsoft.androidtv.rukeyboard`

同时关闭了屏保（`settings put secure screensaver_enabled 0`），因为原来的屏保（Backdrop）已经被移除。

恢复某一个：
```bash
adb shell cmd package install-existing <包名>
```

## 不能删：TV 设置（`com.android.tv.settings`）
这个固件里的手机版设置（`com.android.settings`）**没有桌面图标，也不响应 `android.settings.SETTINGS`**，只能用 `am start -n com.android.settings/.Settings` 直接打开。所以 TV 设置是唯一的设置入口。曾经把它移除过，后来用 `install-existing` 恢复了。

直接打开手机版设置的常用页面：
```bash
adb shell am start -n com.android.settings/.Settings
adb shell am start -n 'com.android.settings/.Settings$WifiSettingsActivity'
adb shell am start -n 'com.android.settings/.Settings$DateTimeSettingsActivity'
```

## 不要动
系统核心（设置、SystemUI、Launcher3、LatinIME 键盘、WebView、Camera2、DocumentsUI、下载/媒体存储、软件包安装程序）、`com.gaoee.led`（前面板时钟）、Google 服务（GMS、GSF、Play 商店）、`com.droidlogic.BluetoothRemote` 和其他 `droidlogic` 硬件组件。
