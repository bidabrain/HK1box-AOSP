# HK1 遥控（红外 / 蓝牙遥控 App）

用手机遥控 HK1 Box，两种模式共用同一套按键，在顶部切换：

- **红外**：用手机的红外发射器（例如小米 14 顶部的红外口）
- **蓝牙**（v1.2 起，需要 Android 9+）：手机作为蓝牙键盘/遥控器（HID 设备）连到盒子，没有红外口的手机也能用，不用对准盒子

## 蓝牙模式
1. 切到"蓝牙"，按提示授予"附近的设备"权限
2. 点"让盒子搜索到本机（120 秒）"，在盒子上打开"设置 → 已连接的设备 → 配对新设备"，选这台手机，两边确认配对
3. 配对后以后打开 App 会自动连接；也可以在 App 里点已配对的盒子手动连接

方向键和数字键按键盘键发送，其余用 HID 消费类按键：确定 = Menu Pick（盒子上是 DPAD_CENTER），返回 = AC Back，主页 = AC Home，
菜单 = Menu，音量 ± / 静音 / 电源 = 对应的消费类按键。长按由盒子自动连发。
盒子端需要打开蓝牙 HID 主机（ROM 里的 `bluetooth.profile.hid.host.enabled=true`，2026-12-06 起的版本带）。

## 红外模式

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

## 下载
从仓库的 Releases 页面下载 `hk1-remote-<版本>.apk`，在手机上直接安装。安装包由 GitHub Actions 自动编译（`.github/workflows/remote-app.yml`）：
- 改动 `remote-app/` 并推送后，会自动编译，安装包在 Actions 页面的构建产物里
- 推送 `remote-v<版本>` 标签（例如 `remote-v1.2`）后，会自动发布一个 Release

签名密钥放在仓库的 Secrets 里：`HK1_KEYSTORE_BASE64`（keystore 文件的 base64）、`HK1_KEYSTORE_PASSWORD`、`HK1_KEY_ALIAS`、`HK1_KEY_PASSWORD`。
同一把密钥签名的新版本才能覆盖安装旧版本；换了密钥要先卸载旧版本。

## 编译
需要 JDK 17 以上和 Android SDK（compileSdk 35）。在 `local.properties` 里写 `sdk.dir`，然后：
```bash
./gradlew assembleRelease
```
产物在 `app/build/outputs/apk/release/app-release.apk`。设置了上面四个签名环境变量时用正式密钥签名（`HK1_KEYSTORE` 是 keystore 文件路径），否则用本机的 debug 密钥。

## 安装到手机
把 APK 传到手机上点开安装，或者手机开启 USB 调试后运行 `adb install app-release.apk`。
