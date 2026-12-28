<div align="center">

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="128" alt="DroidMirroring icon">

# DroidMirroring

**Your Android phone, in a Mac window.**
Native, low-latency mirroring and full keyboard & mouse control for Android, the way iPhone Mirroring feels on a Mac.

[![Latest release](https://img.shields.io/github/v/release/matyle/droidMirroring-mac?include_prereleases&logo=github&label=release)](https://github.com/matyle/droidMirroring-mac/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/matyle/droidMirroring-mac/total?color=orange&logo=github)](https://github.com/matyle/droidMirroring-mac/releases)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-blue?logo=apple)
![Universal](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-lightgrey)
[![License](https://img.shields.io/badge/license-Apache--2.0-green)](LICENSE)

[**⬇ Download for macOS**](https://github.com/matyle/droidMirroring-mac/releases/latest/download/DroidMirroring-universal.dmg) ·
[All releases](https://github.com/matyle/droidMirroring-mac/releases) ·
[Website](https://droidmirroring.kinboard.top/) ·
[Sponsor](#support-the-project) ·
[中文文档](README.md)

<br>

<a href="website/public/video/promo-en.mp4"><img src="website/public/screenshots/tour.gif" width="88%" alt="DroidMirroring in action: tapping, scrolling and swiping on a mirrored Android phone"></a>

<sub>▶ <a href="website/public/video/promo-en.mp4">Watch the 40-second tour</a></sub>

</div>

## Features

| | |
|---|---|
| 📱 **Real-time mirroring** | H.265 / H.264 decoded by VideoToolbox, rendered with Metal, under 80 ms latency over USB |
| 🖥️ **Desktop mode** | Samsung DeX and the Android 14+ freeform desktop on a virtual display that resizes with the Mac window |
| ⌨️ **Keyboard, mouse & trackpad** | Type with the Mac input method (Chinese included), click, scroll, swipe and pinch to zoom; two-way clipboard |
| 📁 **Files & APKs** | Browse device storage, drag files onto the mirror window to send them, drop an APK to install it |
| 🔔 **Notifications** | Phone notifications show up in the macOS Notification Center |
| 📷 **Phone camera** | Use the phone's front or back camera in a Mac window, with zoom and torch |
| 🔊 **Audio** | Play on the Mac, the phone or both; pick system output, an app or the microphone as the source |
| 📡 **USB & Wi-Fi** | Plug in and go, or pair wirelessly on Android 11+; reconnects automatically after a brief drop |
| 🎬 **Recording & screenshots** | Save the device screen to MP4 or PNG |
| 🔀 **Universal binary** | Runs natively on Apple Silicon and Intel Macs |

## A look at the app

<table>
  <tr>
    <td width="50%"><img src="website/public/screenshots/mirror.webp" alt="Typing Chinese with the Mac input method"><p align="center"><sub><b>Mac input method</b>: type Chinese with the Mac's own candidates (new in 1.6.1)</sub></p></td>
    <td width="50%"><img src="website/public/screenshots/desktop.webp" alt="Desktop mode"><p align="center"><sub><b>Desktop mode</b>: Android apps in their own windows</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="website/public/screenshots/files.webp" alt="File manager"><p align="center"><sub><b>File manager</b>: drag and drop, APK install</sub></p></td>
    <td width="50%"><img src="website/public/screenshots/settings.webp" alt="Settings"><p align="center"><sub><b>Settings</b>: quality presets, bezel colors, phone options</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="website/public/screenshots/hero.webp" alt="Mirror window"><p align="center"><sub><b>Mirror window</b>: controls show when the pointer nears the top</sub></p></td>
    <td width="50%"><img src="website/public/screenshots/waiting.webp" alt="Waiting for a device"><p align="center"><sub><b>Connect</b>: USB or Wi-Fi pairing</sub></p></td>
  </tr>
</table>

<sub>Drawn from the app's real layout; the phone's content is made up.</sub>

## Install

1. Download [**DroidMirroring-universal.dmg**](https://github.com/matyle/droidMirroring-mac/releases/latest/download/DroidMirroring-universal.dmg) (older versions on [Releases](https://github.com/matyle/droidMirroring-mac/releases)), open it and drag the app to **Applications**. Requires **macOS 15 (Sequoia)** or later.
2. The app is not notarized, so macOS blocks the first launch. Open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

<details>
<summary>Show the two macOS dialogs</summary>

![Security warning](https://github.com/matyle/picx-images-hosting/raw/master/iShot_2026-06-23_14.14.50.92qsw7j4ek.webp)
![Open Anyway](https://github.com/matyle/picx-images-hosting/raw/master/iShot_2026-06-23_14.15.07.3nsads3z0u.webp)

</details>

## Connect your phone

**USB**
1. On the phone: **Settings → About phone**, tap **Build number** 7 times.
2. **Settings → Developer options**, turn on **USB debugging**.
3. Plug in the cable and tap **Allow** on the phone.

**Wi-Fi (Android 11+)**
1. Turn on **Wireless debugging** in Developer options. The phone and Mac must be on the same network.
2. Click **Add Wireless Device** in DroidMirroring and enter the pairing code shown on the phone (or scan the Wireless Debugging QR code).

## Zero-ADB Companion & Full Suite (KodaPad)

**DroidMirroring** focuses strictly on fast, clean ADB / `scrcpy` screen mirroring, desktop mode, camera streaming, and file management — and will always remain free and open source.

If you prefer **not to keep Developer Options / USB debugging enabled** (for example, when banking or corporate apps block it), or want to turn your Android flagship into a **wireless Mac peripheral workstation**, check out **[KodaPad](https://kodapad.kinboard.top)**:

- **Zero-ADB 1-Tap Wi-Fi Pairing**: Scan once over local Wi-Fi — no Developer Options required.
- **Offline GPU Whisper Voice Typing & 48 kHz Virtual Mic**: Dictate straight into your active Mac cursor with local Apple Silicon GPU Whisper, or route your phone's studio mic into Zoom / calls with Voice Isolation DSP.
- **120 Hz Wireless Trackpad & Foldable Workstation**: Low-latency UDP multi-touch trackpad that expands into a dual-pane deck on unfolded foldables.
- **Biometric Mac Unlock**: Wake and unlock your Mac lock screen or `sudo` prompt with your phone's fingerprint sensor over Bluetooth HID.
- **Clipboard, SMS OTP & Zero-ADB Photo Copy**: Instant text/image clipboard sync, automatic verification code copy, inline notification replies, and direct LAN photo album (`⌘C` full-resolution copy).

👉 Get the **KodaPad Full Edition** (combining the complete Zero-ADB peripheral suite + 120fps mirroring) directly at **[kodapad.kinboard.top](https://kodapad.kinboard.top)**, or download the Companion edition from the App Store.

## FAQ

<details>
<summary><b>Mirroring works but clicks and typing do nothing (Xiaomi / Redmi / POCO)</b></summary>

Also turn on **USB debugging (Security settings)** in Developer options. Without it, Android lets ADB read the screen but not inject input. This applies to USB and Wi-Fi alike; reconnect after enabling it.
</details>

<details>
<summary><b>The device is not detected</b></summary>

- Check that USB debugging is on and you tapped **Allow** on the phone.
- Try another cable or port; charge-only cables carry no data.
- Run `adb devices` in Terminal to see whether macOS sees the phone.
</details>

<details>
<summary><b>The phone connects but mirroring fails</b></summary>

Some devices have no H.265 encoder. Set **Settings → Video → Codec → H.264** and try again. If it still fails, open an [issue](https://github.com/matyle/droidMirroring-mac/issues/new/choose) and paste the error text from the alert.
</details>

<details>
<summary><b>Mirroring is laggy</b></summary>

Use USB instead of Wi-Fi, or lower the bitrate / FPS in Settings.
</details>

More in [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Build from source

```sh
brew install xcodegen
./scripts/bootstrap.sh   # fetches scrcpy-server + adb (sha256-verified), resolves SwiftPM
xcodegen generate
open DroidMirroring.xcodeproj   # then ⌘R
```

Run the package tests with `swift test` inside any `Packages/<name>` directory. Details: [docs/BUILDING.md](docs/BUILDING.md) · architecture: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · contributing: [CONTRIBUTING.md](CONTRIBUTING.md).

## Support the project

DroidMirroring is free and always will be. If it saves you time, a tip helps cover the server and development costs. The app is built with AI coding tools, so most of that is AI tokens. No feature needs a tip, now or later.

<table>
  <tr>
    <td align="center"><img src="website/public/sponsor/wechat.png" width="180" alt="WeChat Pay tip QR code"><br><sub><b>WeChat Pay</b></sub></td>
    <td align="center"><img src="website/public/sponsor/alipay.png" width="180" alt="Alipay tip QR code"><br><sub><b>Alipay</b></sub></td>
    <td align="center"><img src="website/public/sponsor/usdt.png" width="180" alt="USDT address QR code"><br><sub><b>USDT</b></sub></td>
  </tr>
</table>

**USDT** `0xe2e663e673c689f60fae7920688e902c5e0ef66d`<br>
Send only on BNB Smart Chain (BEP20), Ethereum (ERC20), Arbitrum One or Plasma. Any other network loses the funds.

## Credits

DroidMirroring is built on:

- [scrcpy](https://github.com/Genymobile/scrcpy) by Genymobile (Apache-2.0). `scrcpy-server` is bundled unmodified.
- [adb](https://developer.android.com/tools/adb) from Android platform-tools by Google (Apache-2.0).

## License

[Apache-2.0](LICENSE)

## Support

- Bugs & feature requests: [Issues](https://github.com/matyle/droidMirroring-mac/issues)
- X: [@tan_maty](https://x.com/tan_maty) · Community: [linux.do](https://linux.do)

[![Star History Chart](https://api.star-history.com/svg?repos=matyle/droidMirroring-mac&type=Date)](https://star-history.com/#matyle/droidMirroring-mac&Date)
