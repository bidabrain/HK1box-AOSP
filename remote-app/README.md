# HK1 遥控（红外遥控 App）

用手机的红外发射器（例如小米 14 顶部的红外口）遥控 HK1 Box。

- 协议：NEC，38 kHz
- 码表：盒子 `vendor/etc/remote.tab2`（amlogic-remote-2，厂商码 `0xFE01`），原文件存在 `info/remote/`
- 按键：电源、静音、方向键、确定、返回、主页、菜单、音量 ±、数字 0–9
- 方向键和音量键长按约 0.4 秒后会连发
- 界面：Jetpack Compose，深色主题，图标都用 Canvas 绘制，不依赖图标库

| 按键 | 命令 | 盒子上对应的安卓按键 |
|---|---|---|
| 电源 | 0x10 | POWER |
| 静音 | 0x17 | VOLUME_MUTE |
| 上/下/左/右 | 0x19 / 0x1A / 0x1B / 0x1C | DPAD_* |
| 确定 | 0x1D | DPAD_CENTER |
| 返回 | 0x43 | BACK |
| 主页 | 0x11 | HOME |
| 菜单 | 0x15 | MENU |
| 音量 + / − | 0x0E / 0x0F | VOLUME_UP / VOLUME_DOWN |
| 数字 1–9 / 0 | 0x01–0x09 / 0x0A | 1–9 / 0 |

## 编译
需要 JDK 17 以上和 Android SDK（compileSdk 35）。在 `local.properties` 里写 `sdk.dir`，然后：
```bash
./gradlew assembleRelease
```
产物在 `app/build/outputs/apk/release/app-release.apk`，用本机的 debug 密钥签名，只适合自己侧载安装。

## 安装到手机
把 APK 传到手机上点开安装，或者手机开启 USB 调试后运行 `adb install app-release.apk`。
