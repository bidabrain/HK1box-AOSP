# HK1 Box (Amlogic S905X3) LineageOS 移植计划

> 目标：为 HK1 Box（S905X3）移植 LineageOS **平板版（tab）**，以便直接运行手机版 App（重点：安卓版微信，尽量以"平板"身份登录，与手机同时在线）。
> 思路：以官方已支持的 S905X3 设备（Banana Pi M5 `m5_tab` / ODROID-C4 `odroidc4_tab`）为模板，只替换板级部分（DTB、Wi-Fi/BT、网卡、遥控器）；板级信息从 HK1 Box 的第三方 ATV ROM（如 SlimBOX）中提取。
>

原则：**任何会写入盒子 eMMC 的操作，执行前必须暂停并让我确认。**

## 参考设备
- Banana Pi M5：`device/bananapi/m5`，平板版 `m5_tab`，lineage-20.0 / 21.0
- ODROID-C4：`device/hardkernel/odroidc4`，平板版 `odroidc4_tab`
- 公共部分：`device/amlogic/g12-common`（以实际仓库名为准）、`kernel/amlogic/linux-4.9`

## 捷径：先试 SlimBOX AOSP（Android 9）
来源 https://slimboxtv.ru/hk1-box/ ：slimBOXtv 9 / 54 有 ATV 和 AOSP 两个变体，用 USB Burning Tool 线刷，100M 网口版单独出包。
- [ ] 线刷 AOSP 变体（官方刷机路径，不用碰 bootloader）
- [ ] 装普通桌面，`wm density 240`（1080p 时 smallest width = 720dp）
- [ ] 测微信能不能以平板身份登录；不行就看 `ro.build.characteristics` 等属性能不能改（要 root）
- 如果行得通，LineageOS 移植就变成可选项（换来的是 Android 14 和长期维护）；就算不行，这份线刷包也能直接用在阶段 1 和阶段 2

## 阶段 1：备份与救砖准备（必须先做）
- [ ] 下载原厂固件和 ATV ROM 的 USB Burning Tool 线刷包（`.img`），各留一份
- [ ] 准备双公头 USB 线、牙签（按 AV 孔里的复位键）、Amlogic USB Burning Tool（v2.2.x / v3.x）
- [ ] 用 USB Burning Tool 实际刷一次原厂 / ATV ROM，确认救砖路径可用
- [ ] 记录实物信息：内存 / 存储容量、主板丝印、网口千兆还是百兆、Wi-Fi 模块丝印 → `info/hardware.md`

## 阶段 2：离线解包 ATV ROM → `info/rom-analysis.md`
- 工具：device-tree-compiler、android-sdk-libsparse-utils、p7zip-full、binwalk、extract-dtb、khadas/utils（aml_image_v2_packer）
- 解包线刷包 → `_aml_dtb`（gunzip → extract-dtb → dtc）、vendor / system / odm（simg2img → loop mount）、bootloader（strings）
- 收集：Wi-Fi/BT 的 .ko、固件、nvram、wifi rc 脚本、遥控器 cfg/kl、build.prop、fstab.amlogic
- 注意：通用包里可能有多份 DTB、多套 Wi-Fi 驱动，离线结果只是候选，要在阶段 3 上机确认

## 阶段 3：上机确认（盒子运行 ATV ROM，网络 ADB）→ `info/board-summary.md`
- 采集到 `info/live/`：dt model / amlogic-dt-id、lsmod、sdio vendor/device、partitions、by-name、getprop、cpuinfo/meminfo、dmesg、getevent -lp、遥控器键码
- 确定唯一的 DTB、Wi-Fi/BT 芯片和驱动、网卡 PHY；测试 `adb reboot bootloader` 能否进 fastboot，能进就保存 `fastboot getvar all` 的输出

## 阶段 4：LineageOS 源码与参考设备编译
- repo init lineage-21.0、sync，ccache 50G，`breakfast m5_tab`，**先完整编一次 m5_tab** 验证环境

## 阶段 5：设备树 `device/hk1/hk1box/`（从 m5 复制修改）
- AndroidProducts.mk、lineage_hk1box.mk（tablet，`PRODUCT_CHARACTERISTICS := tablet`）
- BoardConfig.mk（继承 g12-common，DTB，分区大小）
- device.mk（Wi-Fi/BT 模块和固件、遥控器 kl/cfg）
- 把 DTS 移植进 4.9 内核树（ethmac/PHY、sdio wifi、gpio、ir、led、memory）
- 平板身份：`ro.build.characteristics=tablet`，`ro.sf.lcd_density` 设为 160–240（smallest width ≥ 600dp）

## 阶段 6：刷入与调试（⚠️ 每一步执行前需确认）
| 功能 | 状态 | 备注 |
|---|---|---|
| 开机到桌面 | | |
| HDMI 输出 / 分辨率 | | |
| 有线网 | | |
| Wi-Fi | | |
| 蓝牙 | | |
| USB 键鼠 | | |
| 遥控器 | | |
| 音频（HDMI） | | |
| 视频硬解 | | |
| 待机 / 唤醒 | | |

## 阶段 7：微信验证
- arm64 版微信；检查 `wm size` / `wm density`；看有没有平板登录选项；测基本功能；先用小号

## 风险
1. bootloader 可能不支持 fastboot 或无法解锁
2. Wi-Fi 芯片因批次而异
3. 4.9 厂商内核的 DTB 和主线 DTB 不通用
4. Mali / 视频解码等 vendor blob 用 LineageOS 自己的，不从 ATV ROM 拷
5. tablet 构建不保证微信一定能触发平板登录

## 参考链接
- https://wiki.lineageos.org/devices/m5_tab/build/
- https://wiki.lineageos.org/devices/odroidc4/
- https://github.com/LineageOS/android_device_amlogic_common/
- https://github.com/LineageOS/android_kernel_amlogic_linux-4.9
- https://forum.xda-developers.com/t/official-unofficial-lineageos-20-for-amlogic-gxl-gxm-g12-sm1-ne-family-devices.4534935/
- https://github.com/khadas/utils
