# HK1 遥控（红外遥控 App）

用手机的红外发射器（例如小米 14 顶部的红外口）遥控 HK1 Box。

- 协议：NEC，38 kHz
- 码表：盒子驱动实际加载的 DTB 内置码表 amlogic-remote-2（厂商码 `0xFE01`）。
  注意：`vendor/etc/remote.tab1/2/3` 开机时**不会加载**（`init.amlogic.rc` 里加载它们的 remotecfg 服务被注释掉了），键值和 DTB 里的不同，不能用。v1.0 用错了这个文件，v1.1 改正
- 按键：电源、静音、方向键、确定、返回、主页、菜单、音量 ±、数字 0–9
- 方向键和音量键长按约 0.4 秒后会连发
- 界面：Jetpack Compose，深色主题，图标都用 Canvas 绘制，不依赖图标库

| 按键 | 命令 | 盒子上对应的安卓按键 |
|---|---|---|
| 电源 | 0x40 | POWER |
| 静音 | 0x41 | VOLUME_MUTE |
| 上 / 下 / 左 / 右 | 0x16 / 0x1A / 0x51 / 0x50 | DPAD_* |
| 确定 | 0x13 | DPAD_CENTER |
| 返回 | 0x19 | BACK |
| 主页 | 0x11 | HOME |
| 菜单 | 0x4C | MENU |
| 音量 + / − | 0x18 / 0x10 | VOLUME_UP / VOLUME_DOWN |
| 数字 1–9 | 0x4E 0x0D 0x0C 0x4A 0x09 0x08 0x46 0x05 0x04 | 1–9 |
| 数字 0 | 0x01 | 0 |

## 编译
需要 JDK 17 以上和 Android SDK（compileSdk 35）。在 `local.properties` 里写 `sdk.dir`，然后：
```bash
./gradlew assembleRelease
```
产物在 `app/build/outputs/apk/release/app-release.apk`，用本机的 debug 密钥签名，只适合自己侧载安装。

## 安装到手机
把 APK 传到手机上点开安装，或者手机开启 USB 调试后运行 `adb install app-release.apk`。
