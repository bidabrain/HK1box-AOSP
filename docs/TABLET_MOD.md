# HK1 Box 平板版固件（基于 SlimBOX AOSP 9.20）

产物：`out/hk1box_slimbox_aosp9.20_tablet.img`（USB Burning Tool 线刷包，1,430,576,668 字节，不进 git）
构建：在 Git Bash 里运行 `bash scripts/build_tablet.sh`，原包默认放在 `rom/img/sbx_hk1_box_aosp_9_20.img`

## 改了什么（只动了 system 和 vendor 分区）
| 改动 | 原值 | 新值 | 作用 |
|---|---|---|---|
| `ro.build.characteristics` | `mbx,nosdcard` | `tablet` | 系统和 App 把设备识别为平板 |
| `ro.product.version` | `slimBOXtv AOSP 9.20` | `… tablet-mod` | 标记改版 |
| vendor `ro.media.camera_usb.faceback` | `false`（USB 摄像头当前置） | `true` | USB 摄像头当后置，方便微信扫一扫等默认找后置摄像头的 App |
| vendor `/bin/factoryreset.sh`（SBX 首次开机脚本） | `hide_bar_status 1`、`hide_nav_bar_status 1` | 都改成 `0` | 刷机后第一次开机就显示状态栏和导航栏 |
| 删除 `/system/priv-app/SBXlauncher_9` | SBX 电视桌面（`com.android.sbxtv`） | — | 让 ROM 自带的 Launcher3（`Recents_9`，`com.android.launcher3`）成为默认桌面 |

原包里本来就有、不需要改的：`ro.sf.lcd_density=240`（1080p 时 smallest width 720dp）、`qemu.hw.mainkeys=0`（导航栏）、`tablet_core_hardware.xml`（平板特性，无 leanback）、手机版 Settings 和 SystemUI。

除了 system 和 vendor（及它们的 VERIFY 校验项），其余各项（bootloader、DTB、boot、recovery、odm、product、logo、vbmeta 等）与原包逐字节相同。vbmeta flags=2（关闭校验），fstab 里没有 verify 标志，所以改 system/vendor 不会触发 dm-verity。

## 构建校验
- `aml_repack.py` 不替换任何项时，能逐字节重建原包（含头部 CRC），说明打包格式还原正确
- system 镜像改完后用 `e2fsck -fn` 检查通过；与原版相比只差 13 个块，且都在原 sparse 的 RAW 区间内
- vendor 改完后同样用 `e2fsck -fn` 检查通过（新 build.prop 有 1 个块落在原包跳过的区域，已作为数据写入）
- 把新包重新解包：除了 system、vendor 及其 VERIFY，其余各项与原包一致；这两个分区还原后与修改后的镜像相同；VERIFY 的 sha1 和头部 CRC 都正确

## 上机验证（2026-11-29，已刷入 HK1 Box）
| 项目 | 结果 |
|---|---|
| 版本 / 设备类型 | `slimBOXtv AOSP 9.20 tablet-mod` / `tablet` ✅ |
| 默认桌面 | `com.android.launcher3/.Launcher`，SBX 电视桌面已删除 ✅ |
| 屏幕 | 1920x1080，density 240，`sw720dp`（满足平板条件）✅ |
| USB 摄像头朝向 | `faceback=true` ✅（还没插摄像头测试） |
| 前面板时钟 | `vfdsrv` 在运行 ✅ |
| 开机向导 | `device_provisioned=1`，`user_setup_complete=1`，直接进桌面 ✅ |
| 网络 ADB | Wi-Fi 下 `adb connect IP:5555` 可用 ✅ |
| 状态栏 / 导航栏 | 默认被 SBX 的开关隐藏，改设置后已显示 ✅（见下方） |
| 待处理 | 不接 HDMI 时输出模式是 `576cvbs` |

### 打开状态栏和导航栏
SBX/Amlogic 在 system 设置表里加了两个开关，默认都是 1（隐藏）：
```bash
adb shell settings put system hide_bar_status 0
adb shell settings put system hide_nav_bar_status 0
adb reboot   # SystemUI 是常驻进程，要重启才会重新读取
```
重启后底部导航栏有：电源、截图/分屏、音量 -、返回、主页、多任务、音量 +；顶部状态栏有时间和 Wi-Fi。
这两个值存在 `/data` 里。原版固件由 SBX 首次开机脚本 `vendor/bin/factoryreset.sh` 设成 1；从 2026-11-29 这版平板固件起，构建脚本已把它改成 0，刷机后默认就显示。

注意：不要对 SystemUI 执行 `dumpsys activity service com.android.systemui`，这个固件的 `NavigationBarFragment.dump` 有 bug（`Unknown mode -1`），会让 SystemUI 崩溃重启。

## 刷机（⚠️ 会清空 eMMC，由你自己操作）
1. 先确认手里有原厂固件或原版 SlimBOX 线刷包，以及 USB Burning Tool 能识别盒子（救砖路径）
2. USB Burning Tool → 文件 → 导入 `hk1box_slimbox_aosp9.20_tablet.img`
3. 盒子断电，牙签按住 AV 孔里的复位键，用双公头 USB 线连电脑（一般是靠近 TF 卡槽的 USB2.0 口），工具识别后松开
4. 勾选"擦除 flash"，点"开始"，等到 100%

## 刷完后（不接屏幕也行）
固件默认开着免授权的 root 网络 ADB（`ro.adb.secure=0`，端口 5555）。插 HDMI 假负载后，在路由器上查到盒子的 IP：
```bash
adb connect 盒子IP:5555
adb shell getprop ro.build.characteristics          # 应为 tablet
adb shell cmd package resolve-activity -a android.intent.action.MAIN -c android.intent.category.HOME
```
如果按 Home 弹出桌面选择框，或者没有进 Launcher3：
```bash
adb shell cmd package set-home-activity com.android.launcher3/.Launcher
```
看界面：Windows 上用 scrcpy，或者浏览器版 ws-scrcpy。

## 已知限制 / 待实测
- **32 位系统**：内核（ARM 4.9.113）和用户空间都是 32 位，只能装带 `armeabi-v7a` 库的 App。新版微信是否还提供 32 位，要实测（`adb install` 报 `INSTALL_FAILED_NO_MATCHING_ABIS` 就是不支持）
- **网卡**：这个包的 DTB 配的是外置千兆 PHY。如果盒子是百兆版，有线网可能不通，Wi-Fi 不受影响
- **Google 服务**：内置的是 Android TV 版 GMS（PrebuiltGmsCorePano）和 TV 版的开机向导和商店，在平板模式下 Play 商店可能不正常。App 用 `adb install` 安装更稳
- TvSettings、Katniss（TV 语音搜索）等 TV 组件仍然保留，避免影响开机
