# HK1 Box 板级信息（上机实测 2026-11-28）

采集方式：盒子运行 SlimBOX ATV（`ro.product.version=ATV`，build 20200716），通过网络 ADB（<box-ip>:5555）读取。原始输出在 `info/live/`。

| 项目 | 结果 | 依据 |
|---|---|---|
| **网口** | **千兆版**：外置 Realtek RTL8211F | MDIO `phy_id = 0x001cc916`，驱动 `RTL8211F Gigabit Ethernet`；DTB `internal_phy = 0` |
| DTB | `sm1_s905x3_u218`，与 AOSP 9.20 包里的 DTB 相同 | `/proc/device-tree/amlogic-dt-id` |
| **Wi-Fi / BT** | Broadcom **BCM4339**（AP6335 模组），SDIO `02d0:4339`，驱动 `dhd.ko` | 固件 `/vendor/etc/wifi/6335/fw_bcm4339a0_ag.bin`，nvram `nvram_ap6335.txt`，`clm.blob`，`config.txt` |
| 内存 | 4 GB（MemTotal 3.4 GB，被保留内存占掉一部分） | `/proc/meminfo` |
| eMMC | 64 GB，SK Hynix（manfid 0x90，名称 `hC8aP>`），`/data` 约 53 GB | `/sys/class/mmc_host/emmc` |
| 系统位数 | 32 位（`armeabi-v7a,armeabi`），ATV 版也一样 | getprop |
| 输入设备 | `aml_keypad`（红外遥控）、`aml_vkeypad`、`cec_input`、`vad_keypad` | `getevent -lp` |
| 显示 | 当前输出模式 `576cvbs`（没检测到 HDMI，回落到 AV 复合输出），`wm size` 1920x1080 / density 320 | `/sys/class/display/mode` |
| ADB | ATV 版同样默认开着网络 ADB（`persist.sys.wifi.adb=true`） | getprop |

## 对固件方案的影响
- **`out/hk1box_slimbox_aosp9.20_tablet.img` 和这台盒子匹配**：千兆 PHY、DTB 相同，不需要 100 LAN 包
- Wi-Fi 用 AP6335/BCM4339 + bcmdhd，这是很常见的组合。以后做 LineageOS 时，厂商 4.9 内核和主线内核（brcmfmac）都支持
- 不接显示器时，输出会回落到 576cvbs，所以长期无屏运行建议插 HDMI 假负载，把输出固定在 1080p
