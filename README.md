# HK1box-AOSP

给 **HK1 Box**（Amlogic S905X3，SM1）做的 64 位 **AOSP 14** 固件，基于 BayLibre 的 yukawa（VIM3L）设备树和 6.1 内核。另外附带一个手机遥控 App。

> 个人项目，只在一台 HK1 Box（4 GB 内存 / 64 GB eMMC，SK Hynix）上测试过。刷机有变砖风险，后果自负。

## 下载

- **USB 线刷包**：[最新版](https://github.com/bidabrain/HK1box-AOSP/releases/latest)（当前 v1.3），下载 `hk1box-aosp14-usbburn.zip`（约 980 MB）。
  - v1.3 更新：电视模式主页换成 Aerial，选中的应用有明显的高亮框；播放 25/50 帧视频时不再切换 HDMI 刷新率，不会黑屏一下。各版本的改动见 [Releases](https://github.com/bidabrain/HK1box-AOSP/releases)。
  - 刷机步骤简述：
    1. 解压得到 `hk1box-aosp14-usbburn.img`，用 Amlogic USB Burning Tool（v2.x 或 v3.x）"导入烧录包"。
    2. 选项保持默认："擦除 flash"勾选，"擦除 bootloader"不勾。
    3. 盒子断电，用双公头 USB 线连接电脑；按住 AV 孔里的复位键再通电，工具识别后点"开始"。
    4. 刷完断开 USB 线重新通电。第一次开机要建分区、装预装应用，需要几分钟。
  - 详细说明见 Release 页面。
  - 只适用于 HK1 Box（S905X3），eMMC 至少 8 GB。刷机会清空 eMMC，原厂 bootloader 保持不动，可以随时刷回原厂或 SlimBOX 固件。
  - 可以用同一页的 `SHA256SUMS` 校验 zip 和解压后的 img 是否完整。
  - 从旧版本升级也要整包重刷，数据不会保留。
- **手机遥控 App**：见[下面](#手机遥控-appremote-app)。

## 功能

- **两种使用方式，可以切换**
  - 桌面模式：Smart Dock 任务栏，应用以窗口打开，用鼠标操作像电脑
  - 电视模式：Aerial 主页（仿 Apple TV 的电视桌面），应用全屏，用遥控器操作
  - 切换方法：打开"切换模式"App，确认后重启
- **"待机"App**：用鼠标点一下就让盒子息屏待机，和按遥控器电源键一样；长按或右键图标选"关机或重启"，弹出系统电源菜单
- **硬件视频解码**：H.264 和 VP9 走 V4L2 有状态解码器加 Codec2，最高 1080p。视频画面由独立的 VD1 视频层显示
- **遥控**
  - 原装红外遥控器（DTB 内置码表）
  - 蓝牙键盘 / 鼠标 / 遥控器（HID）
- **蓝牙耳机和音箱**（A2DP，耳机上的音量键和播放键用 AVRCP）
  - 下面的手机 App
- **启动方式**
  - TF 卡：一次性启动，不动 eMMC，用于测试和救砖
  - eMMC：装在原厂启动区之后，原厂 bootloader 保持不动
- **预装应用**：Fennec 浏览器（已预设硬解和移动版网页）、BB Cast（默认输入法，用遥控器打拼音）、Fcitx5 输入法、Smart Dock、Aerial 电视桌面。都是首次开机时作为普通应用安装，可以正常更新和卸载

## 手机遥控 App（`remote-app/`）

- 红外和蓝牙两种模式，共用一套按键
- 支持 Android 9 及以上
- 从 [Releases](../../releases) 下载 `hk1-remote-*.apk` 就能直接安装
- 详细说明见 [remote-app/README.md](remote-app/README.md)

## 目录

| 路径 | 内容 |
|---|---|
| `scripts/` | 同步源码、编译（内核、u-boot、AOSP）、写 TF 卡和 eMMC 的脚本 |
| `scripts/apply_hk1_android.sh` | 把 HK1 的改动打到 AOSP 源码树上，包括设备配置、框架补丁、Codec2、HWC 等 |
| `scripts/apply_hk1_kernel.sh` | 内核补丁，包括 DTB、显示层、视频解码器修复 |
| `android/hk1box/` | 设备专用文件：init 脚本、SELinux、红外守护进程、切换模式 App、上传 App、overlay |
| `hk1-dts/` | HK1 Box 的设备树 |
| `remote-app/` | 手机遥控 App（Kotlin + Jetpack Compose） |
| `info/` | 从原厂 / SlimBOX 固件里采集的硬件信息和日志，网络标识已脱敏 |
| `docs/` | 早期计划和 SlimBOX 平板改版的记录 |
| `tools/` | Amlogic 镜像解包 / 打包、sparse 镜像等小工具 |

## 编译

需要一台 x86_64 Linux 主机，或者 Windows 上的 WSL2 Ubuntu 24.04。还需要约 300 GB 磁盘空间和 32 GB 内存。

```bash
# 1. 准备编译环境（root），然后同步 BayLibre AOSP 14 yukawa 源码和内核
sudo bash scripts/setup_build_env.sh <user>
bash scripts/sync_aosp_yukawa.sh

# 2. 内核和 u-boot
bash scripts/build_kernel_yukawa.sh
HK1_STORAGE=tf bash scripts/build_uboot_hk1.sh      # 或 HK1_STORAGE=emmc

# 3. 系统
HK1_STORAGE=tf HK1_OSD2=1 bash scripts/build_yukawa.sh
```

编译前要准备三样东西，它们都**不在仓库里**：

1. **第三方 APK**：放到 `out/apk/`。下载地址见 `scripts/apply_hk1_android.sh` 的注释，来源是 F-Droid 和 GitHub Releases。
   - Smart Dock
   - Fennec
   - Fcitx5
   - Aerial（`out/apk/aerial/aerial-standard.apk`，v2.32）
   - BB Cast（`out/apk/bbcast/bb-cast-1.1.2.apk`）
2. **adb 公钥**：默认读取本机的 `~/.android/adbkey.pub`，让盒子从第一次开机就信任这台电脑。也可以用 `ADB_PUBKEY` 指定。
   - 给别人用的镜像（比如发布的线刷包）要加 `HK1_PUBLIC=1` 编译：不带公钥，也不带 Wi-Fi 配置。
3. **开机自动连 Wi-Fi（可选）**：写在 `out/hk1-wifi.conf` 里，格式见脚本注释。

## 安装

- **USB 线刷包**（推荐，不需要 TF 卡）：`scripts/make_hk1_burn.sh` 生成 `out/burn/hk1box-aosp14-usbburn.img`，用 Amlogic USB Burning Tool 刷入。
  - 以 SlimBOX AOSP 9.20 的线刷包为底：原厂 bootloader、DDR 初始化保持不变，所以随时可以再刷回原厂或 SlimBOX。
  - 分区表：原厂分区保留到 `tee`，之后是一个从 1494 MiB 铺到 eMMC 末尾的 `hk1aosp` 分区，装我们的 u-boot、boot、dtbo、super 等（稀疏镜像）。
  - 启动：原厂 u-boot 用出厂默认的 `storeboot` 读取 `boot` 分区。这里放的是一个安卓启动镜像，内核是我们的 u-boot（ARM64 Image 头加一段跳板代码，`android/hk1box/tools/uboot_tramp.S`）。不用改原厂 env。
  - **自适应容量**：第一次开机时，我们的 u-boot 发现 eMMC 末尾没有分区表（或和 `hk1_partitions_emmc.txt` 不符），会按实际容量写出备份 GPT，userdata 占满剩余空间。
    - 这个 u-boot 编译时就规定只写 LBA 0 和末尾 33 个扇区（`HK1_GPT_BACKUP_ONLY`），不会覆盖 LBA 1 起的原厂 bootloader。
  - 刷机会清空 eMMC 上的全部数据。
  - 已在一台 64 GB 的盒子上用 USB Burning Tool 实际刷过；其他容量没有实机测试过。
- **TF 卡**：用 `scripts/make_hk1_sdcard.sh` 生成整卡镜像，再用 balenaEtcher 或 Rufus 写卡。
  - 原厂 u-boot 会通过 TF 卡上的 autoscript 引导我们的 u-boot，不会写 eMMC。
- **eMMC**：先从 TF 卡系统启动，再在电脑上运行 `scripts/make_hk1_emmc.sh`，用法见脚本开头。
  - 会清除 eMMC 上原来的系统，但保留原厂的启动区。
  - 救砖：开机时按住复位键，从 TF 卡升级启动。

脚本通过 adb 操作盒子。网络 adb 要先设置 `HK1_ADB=<盒子IP>:5555`。

## 致谢 / 许可

- 基础代码：AOSP、[BayLibre yukawa](https://gitlab.baylibre.com/baylibre/amlogic/atv)、Linux 内核、U-Boot，各自沿用原有许可证。
- 预装应用（不在本仓库内，编译时自行下载）：
  - [Smart Dock](https://github.com/axel358/smartdock)（GPL-3.0）
  - [Aerial](https://github.com/pengchujin/aerial-tv)（MIT）
  - Fennec（MPL-2.0）
  - Fcitx5 Android（LGPL-2.1）
  - [BB Cast](https://github.com/imbbbbb/bb-cast)（[PolyForm Noncommercial 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)，只允许非商业使用）
    Required Notice: Copyright (c) 2026 小声逼逼 (https://github.com/imbbbbb)
