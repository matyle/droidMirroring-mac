# DroidMirroring Roadmap & Product Scope

## 定位与边界（Open-Source Baseline vs. KodaPad）

**DroidMirroring** 的核心使命是做 macOS 上最干净、原生、低延迟的 **开源 Android 屏幕镜像与 ADB 工作台**（Apache-2.0）：

- **DroidMirroring（本仓库 · 永久免费开源基线）**：
  - 聚焦需要 **USB 调试 / Android 11+ 无线调试** 的全部核心能力：H.265 / H.264 / AV1 VideoToolbox 硬解与 Metal 零拷贝渲染、Mac 原生中文输入法候选框打字、Force Touch 触控板多指导航手势、Samsung DeX / Android 14+ 桌面模式（含内置应用启动器）、手机前后摄像头取景窗口、按需加载相册与访达式 `/sdcard` 文件/APK 管理。
  - **不包含** 独立常驻 Android 客户端与免调试外设服务，保持工程依赖极简、构建透明。
- **KodaPad（独立商业完整版 / 应用商店伴侣版 · [kodapad.kinboard.top](https://kodapad.kinboard.top)）**：
  - 面向不便开启开发者选项或需要将手机作为 **Mac 无线外设** 的用户，提供免调试扫码直连、本地 GPU Whisper 离线语音输入、48 kHz 虚拟麦克风、120 Hz 无线触控板（含折叠屏双栏工作站）、蓝牙 HID 指纹一键解锁 Mac 锁屏与 `sudo`、验证码自动提取与免调试局域网相册直拷。

---

## 里程碑状态

| 里程碑 | 状态 | 目标与进展 |
| :--- | :--- | :--- |
| **M1 工程底座** | ✅ 已完成 | XcodeGen + 6 大模块化 Swift Package (`SharedModels`, `ADBKit`, `ScrcpyClient`, `MirrorEngine`, `FusionEngine`, `DeviceDiscovery`) + 自动拉取校验 `adb` / `scrcpy-server` |
| **M2 低延迟镜像核心** | ✅ 已完成 | `scrcpy 5.1` 协议栈 + `VideoToolbox` 硬解 + `CAMetalLayer` 单槽 `DisplayMailbox` 零积压渲染 + Mac 原生中文输入法 + 折叠屏自动切屏 + Force Touch 三指手势 + 30 项自定义快捷键 |
| **M3 相册与文件管理** | ✅ 已完成（应用内）<br>🅿 暂缓（访达扩展） | 原生 ADB Sync 协议 + SQLite 目录缓存 + 现代化面包屑文件浏览器 + `⌘C` 原片/文件直接复制粘贴 + 拖放安装 `.apk` / `.xapk` + 按可见视口懒加载手机相册 |
| **M4 桌面模式与相机** | ✅ 已完成 | Android 14+ 自由窗口 / Samsung DeX 虚拟显示器 + 窗口拖拽动态分辨率（Flex Resize）+ 内置桌面应用启动器（兼容 ColorOS / realme UI）+ 断开自动还原系统设置 + 手机前后主摄取景/变焦/闪光灯/录制窗口 |
| **M5 开源生态与分发** | ⏳ 持续演进 | 开源文档、官网 (`droidmirroring.kinboard.top`)、一键脱敏诊断报告已上线；后续聚焦多语言本地化（`zh-Hans` / `en`）、多设备并行侧栏与稳定性打磨 |

---

## 后续开源维护计划（Backlog）

- [ ] **双语完整国际化 (`Localizable.xcstrings`)**：统一梳理简体中文与英文界面文案，跟随系统语言自动切换。
- [ ] **折叠屏开合无黑帧过渡**：在折叠屏内外屏切换重建解码会话期间保留上一关键帧画面做交叉淡入，消除短暂黑屏闪烁。
- [ ] **从文件管理器直接拖出文件到 macOS 桌面 / 访达**：基于 `NSFilePromiseProvider` 实现按需流式拖出下载。
- [ ] **多台测试机并行快捷切换**：适合安卓客户端开发者的多机同时在线快速切屏与批量装包体验。
