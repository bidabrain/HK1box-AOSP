# SlimBOX AOSP 9.20 (HK1 Box) 离线分析

来源：`rom/sbx_hk1_box_aosp_9_20(1).zip` → `sbx_hk1_box_aosp_9_20.img`（Amlogic USB Burning Tool v2 格式，28 项）。
解包工具：`tools/aml_unpack.py`、`tools/simg2img.py`、`tools/fdtdump.py`（纯 Python 实现，不需要 sudo）；ext4 镜像用 WSL 里的 `debugfs` 读取。

## 结论
| 项目 | 结果 | 影响 |
|---|---|---|
| **系统位数** | **全 32 位**：内核 `Linux-4.9.113` 的 uImage arch=ARM（32 位），`ro.zygote=zygote32`，`abilist=armeabi-v7a,armeabi`，没有 `/system/lib64` | 只能装 32 位 App。新版微信如果只提供 arm64，就装不上。这是改造 SlimBOX 路线的最大限制 |
| 系统性质 | 名叫 AOSP，实际是电视版改的：带 TvSettings、Katniss、PrebuiltGmsCorePano（Android TV 版 GMS）、SBXlauncher_9、AtvRemoteService；同时也有手机版 Settings、SystemUI、Recents_9 | 改成平板界面比较容易：换桌面、换 GMS、改 characteristics |
| 已有的平板化设置 | `ro.sf.lcd_density=240`，`qemu.hw.mainkeys=0`（显示导航栏），`ro.vendor.platform.is.tv=0` | 1080p 下 smallest width = 720dp，已经满足平板条件 |
| 设备类型 | `ro.build.characteristics=mbx,nosdcard` | 改成 tablet 后，系统和 App 会把它当平板 |
| ADB | `ro.adb.secure=0`、`ro.secure=0`、`ro.debuggable=1`、`persist.service.adb.enable=1`、`service.adb.tcp.port=5555` | **开机就有免授权的 root 网络 ADB**，不接屏幕也能直接 `adb connect IP:5555` |
| DTB | 单份，`amlogic-dt-id = "sm1_s905x3_u218"` | 文本版在 `info/dtb/aml_dtb.dts` |
| 网卡 | `internal_phy = <0x0>`，`pinctrl = external_eth_pins` → **外置千兆 PHY 版** | 如果盒子是百兆版，这个包的有线网会不通（Wi-Fi 不受影响）；那就要用 100 LAN 包，或者改 DTB |
| Wi-Fi/BT | 通用包：8188eu、8189es、8723bs/bu/ds/du、8822bs/bu/cs、bcmdhd/dhd（AP6xxx）、ssv6051/6x5x、mt7601/7603/76x8、qca6174/9377 | 开机后自动识别，具体芯片要上机看 `lsmod` |
| 遥控器 | `vendor/usr/keylayout/` 下有 37 个 kl 文件，DTB 里有 `remote_pin` | 可以直接沿用 |
| AVB | 有 `vbmeta.PARTITION`（4096 字节） | 改 system/vendor 之前，要确认 dm-verity 是否强制校验 |

## 分区表（DTB `partitions` 节点）
logo 8M · recovery 24M · misc 8M · dtbo 8M · cri_data 8M · rsv 16M · metadata 16M · vbmeta 2M · param 16M · boot 16M · tee 32M · vendor 320M · odm 128M · system 1856M · product 128M · cache 1120M · data（剩余全部）

## 文件
- `info/props/*.build.prop`：system / vendor / product 的属性
- `info/dtb/aml_dtb.dts`：反编译后的 DTB
- `rom/unpacked/`：各分区原文件和 `*.raw` ext4 镜像（不进 git）
