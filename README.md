<div align="center">

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="128" alt="DroidMirroring 图标">

# DroidMirroring

**把你的 Android 手机装进 Mac 的一个窗口里。**
原生、低延迟的 Android 屏幕镜像，键盘鼠标完整操控 —— 像 Mac 上的 iPhone 镜像一样顺手。

[![Latest release](https://img.shields.io/github/v/release/matyle/droidMirroring-mac?include_prereleases&logo=github&label=release)](https://github.com/matyle/droidMirroring-mac/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/matyle/droidMirroring-mac/total?color=orange&logo=github)](https://github.com/matyle/droidMirroring-mac/releases)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-blue?logo=apple)
![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-通用二进制-lightgrey)
[![License](https://img.shields.io/badge/license-Apache--2.0-green)](LICENSE)

[**⬇ 下载 macOS 版**](https://github.com/matyle/droidMirroring-mac/releases/latest/download/DroidMirroring-universal.dmg) ·
[历史版本](https://github.com/matyle/droidMirroring-mac/releases) ·
[官网](https://droidmirroring.kinboard.top/) ·
[赞赏](#赞赏支持) ·
[English](README_en.md)

<br>

<a href="website/public/video/promo-zh.mp4"><img src="website/public/screenshots/zh/tour.gif" width="88%" alt="DroidMirroring 演示：在镜像的安卓手机上点击、滚动和滑动"></a>

<sub>▶ <a href="website/public/video/promo-zh.mp4">观看 40 秒演示视频</a></sub>

</div>

## 功能

| | |
|---|---|
| 📱 **实时镜像** | H.265 / H.264 由 VideoToolbox 硬解、Metal 渲染，USB 下延迟低于 80 ms |
| 🖥️ **桌面模式** | 在虚拟显示器上运行 Samsung DeX 和 Android 14+ 自由窗口桌面，分辨率随 Mac 窗口缩放 |
| ⌨️ **键盘、鼠标、触控板** | 用 Mac 输入法直接打中文，点击、滚动、滑动、双指捏合缩放；剪贴板双向同步 |
| 📁 **文件与 APK** | 浏览设备存储，把文件拖到镜像窗口即可传到手机，拖入 APK 直接安装 |
| 🔔 **通知同步** | 手机通知实时出现在 macOS 通知中心 |
| 📷 **手机相机** | 在 Mac 窗口里用手机前后摄像头，支持变焦和闪光灯 |
| 🔊 **音频** | Mac、手机或双端播放；音源可选系统输出、单个应用或麦克风 |
| 📡 **USB 与 Wi-Fi** | 插线即用，或在 Android 11+ 上无线配对；短暂断线自动重连 |
| 🎬 **录屏与截图** | 把设备画面存成 MP4 或 PNG |
| 🔀 **通用二进制** | 原生支持 Apple Silicon 和 Intel Mac |

## 界面一览

<table>
  <tr>
    <td width="50%"><img src="website/public/screenshots/zh/mirror.webp" alt="用 Mac 输入法打中文"><p align="center"><sub><b>Mac 输入法</b>：用 Mac 自带的候选框打中文（1.6.1 新增）</sub></p></td>
    <td width="50%"><img src="website/public/screenshots/zh/desktop.webp" alt="桌面模式"><p align="center"><sub><b>桌面模式</b>：安卓应用各开一个窗口</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="website/public/screenshots/zh/files.webp" alt="文件管理"><p align="center"><sub><b>文件管理</b>：拖放传输、安装 APK</sub></p></td>
    <td width="50%"><img src="website/public/screenshots/zh/settings.webp" alt="设置"><p align="center"><sub><b>设置</b>：画质预设、边框颜色、手机选项</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="website/public/screenshots/zh/hero.webp" alt="镜像窗口"><p align="center"><sub><b>镜像窗口</b>：指针移到顶部时才显示控制按钮</sub></p></td>
    <td width="50%"><img src="website/public/screenshots/zh/waiting.webp" alt="等待设备"><p align="center"><sub><b>连接</b>：USB 或 Wi-Fi 配对</sub></p></td>
  </tr>
</table>

<sub>按应用的真实界面绘制，手机里的内容为虚构示例。</sub>

## 安装

1. 下载 [**DroidMirroring-universal.dmg**](https://github.com/matyle/droidMirroring-mac/releases/latest/download/DroidMirroring-universal.dmg)（历史版本见 [Releases](https://github.com/matyle/droidMirroring-mac/releases)），打开后把应用拖进 **应用程序**。需要 **macOS 15 (Sequoia)** 或更高版本。
2. 应用未经公证，macOS 会拦截首次打开。先双击打开一次，再到 **系统设置 → 隐私与安全性**，点 **仍要打开**。

<details>
<summary>查看这两个系统对话框</summary>

![安全警告](https://github.com/matyle/picx-images-hosting/raw/master/iShot_2026-06-23_14.14.50.92qsw7j4ek.webp)
![仍要打开](https://github.com/matyle/picx-images-hosting/raw/master/iShot_2026-06-23_14.15.07.3nsads3z0u.webp)

</details>

## 连接手机

**USB**
1. 手机上：**设置 → 关于手机**，连续点 **版本号** 7 次。
2. **设置 → 开发者选项**，打开 **USB 调试**。
3. 插上数据线，在手机上点 **允许**。

**Wi-Fi（Android 11+）**
1. 在开发者选项里打开 **无线调试**。手机和 Mac 要在同一网络。
2. 在 DroidMirroring 里点 **添加无线设备**，输入手机上显示的配对码（或使用无线调试二维码扫码）。

## 免调试外设伴侣与完整版（KodaPad）

**DroidMirroring** 专注于纯粹的 ADB / `scrcpy` 低延迟屏幕镜像、桌面模式与存储管理，并将始终保持免费开源。

如果你的手机不便长期开启「开发者选项 / USB 调试」（例如受银行、政务或企业办公 App 检测限制），或者希望把 Android 手机进一步变成 Mac 的**日常无线外设与跨屏伴侣**，可以了解我们的独立商业产品 **[KodaPad](https://kodapad.kinboard.top)**：

- **免开发者选项扫码即连**：同一 Wi-Fi 下手机扫一次码即可后台无感重连，零调试门槛。
- **离线 AI 语音输入 & 48 kHz 虚拟麦克风**：按住说话通过 Mac 本地 Apple Silicon GPU 运行 `Whisper` 离线转文字秒上屏，或把手机旗舰麦变成电脑会议/通话的高清降噪无线麦。
- **120 Hz 无线触控板 & 折叠屏双栏工作站**：低延迟多指手势触控，折叠屏展开自动切换「左触控板 + 右语音/快捷键」工作台。
- **蓝牙指纹一键解锁 Mac**：Mac 锁屏亮屏或终端输入 `sudo` 时自动唤醒手机，按一下手机指纹即通过蓝牙 HID 安全填密解锁。
- **跨屏剪贴板、验证码与免调试相册**：图文双向剪贴板、短信验证码自动提取复制、微信/短信通知原位回复，以及免调试直读手机相册（悬停 `⌘C` 直接复制无损原图）。

👉 需要上述伴侣能力的用户，可直接前往 **[kodapad.kinboard.top](https://kodapad.kinboard.top)** 购买 **KodaPad 完整版**（集成全部免调试外设伴侣 + 满血高刷投屏），或在应用商店搜索下载伴侣版。

## 常见问题

<details>
<summary><b>能看到画面但点击、打字没反应（小米 / 红米 / POCO）</b></summary>

在开发者选项里额外打开 **USB 调试（安全设置）**。不开的话，Android 只允许 ADB 读屏幕、不允许模拟输入。有线和无线都需要；打开后重新连接设备。
</details>

<details>
<summary><b>检测不到设备</b></summary>

- 确认已开启 USB 调试，并在手机上点了 **允许**。
- 换一根线或换个接口；只能充电的线不传数据。
- 在终端运行 `adb devices`，看 macOS 能否识别手机。
</details>

<details>
<summary><b>能连上但投屏失败</b></summary>

有些设备没有 H.265 编码器。把 **设置 → 视频 → 编解码器** 改成 **H.264** 再试。仍然失败的话，请提 [issue](https://github.com/matyle/droidMirroring-mac/issues/new/choose) 并贴上弹窗里的报错原文。
</details>

<details>
<summary><b>画面卡顿</b></summary>

改用 USB 连接，或在设置里调低码率 / 帧率。
</details>

更多见 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)。

## 从源码构建

```sh
brew install xcodegen
./scripts/bootstrap.sh   # 拉取 scrcpy-server 与 adb（校验 sha256），解析 SwiftPM 依赖
xcodegen generate
open DroidMirroring.xcodeproj   # 然后 ⌘R
```

在任一 `Packages/<name>` 目录下运行 `swift test` 跑单元测试。详见 [docs/BUILDING.md](docs/BUILDING.md) · 架构：[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · 贡献：[CONTRIBUTING.md](CONTRIBUTING.md)。

## 赞赏支持

DroidMirroring 免费，以后也是。如果它帮你省了时间，赞赏可以帮忙分担服务器费用和开发成本：应用现在主要用 AI 编程工具开发，大头是 AI token 费用。任何功能都不需要赞赏才能用，以后也不会。

<table>
  <tr>
    <td align="center"><img src="website/public/sponsor/wechat.png" width="180" alt="微信赞赏码"><br><sub><b>微信</b></sub></td>
    <td align="center"><img src="website/public/sponsor/alipay.png" width="180" alt="支付宝收款码"><br><sub><b>支付宝</b></sub></td>
    <td align="center"><img src="website/public/sponsor/usdt.png" width="180" alt="USDT 地址二维码"><br><sub><b>USDT</b></sub></td>
  </tr>
</table>

**USDT** `0xe2e663e673c689f60fae7920688e902c5e0ef66d`<br>
只支持 BNB Smart Chain (BEP20)、Ethereum (ERC20)、Arbitrum One、Plasma 网络，转到其他网络的资金无法找回。

## 致谢

DroidMirroring 基于：

- Genymobile 的 [scrcpy](https://github.com/Genymobile/scrcpy)（Apache-2.0），`scrcpy-server` 原样打包。
- Google Android platform-tools 中的 [adb](https://developer.android.com/tools/adb)（Apache-2.0）。

## 许可证

[Apache-2.0](LICENSE)

## 支持

- 问题反馈与建议：[Issues](https://github.com/matyle/droidMirroring-mac/issues)
- X：[@tan_maty](https://x.com/tan_maty) · 社区：[linux.do](https://linux.do)
