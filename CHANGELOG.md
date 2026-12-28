# Changelog

All notable changes to DroidMirroring will be documented in this file.

## [Unreleased]

## [v1.9.4] - 2026-12-28

### 架构与定位收敛
- **回归纯粹投屏开源基线**：移除早期实验性的 `CompanionKit` 与 `Android/` 伴侣骨架代码，使 `DroidMirroring` 保持零额外后台服务、纯粹轻量的 `ADB + scrcpy` 屏幕镜像与文件管理架构；免调试外设伴侣能力（离线语音输入、无线触控板、蓝牙指纹解锁、免调试相册）独立演进为商业版 **[KodaPad](https://kodapad.kinboard.top)**
- **文件管理器体验升级**：升级顶部面包屑路径导航、文件夹/文件统计胶囊、应用目录语义图标与悬停一键复制（`⌘C`）/ 下载操作
- **界面视觉更新**：设备首页、文件、相册、无线连接、设置、菜单栏与投屏「更多」面板统一为石墨灰 + 钴蓝配色

### 修复
- **采集不到手机声音时投屏断开或反复重连（#8）**：自动改用 `playback` 方式采集，仍不可用时只投画面；手动选择过音频来源的，不会被改成 `playback`
- **没有声音时缺少提示（#12）**：手机声音无法采集时，投屏窗口会显示提示
- **修改音频设置后需要重启 App 才重新尝试**：现在改完设置即会重新尝试采集声音

## [v1.9.3] - 2026-12-28

### 新增
- **桌面模式应用启动器**：桌面模式工具栏和「更多」菜单新增应用列表，可搜索并直接启动手机应用；适用于系统桌面不支持副屏的机型（如 realme UI / ColorOS）（#29）
- **免调试伴侣配对**：无线连接弹窗的「免调试伴侣」支持用地址加 6 位配对码配对，可接收手机发来的剪贴板文本，并提供伴侣 APK 下载入口

### 修复
- **桌面模式导致手机桌面图标消失（#29）**：不再修改系统的 `enable_taskbar` 设置
- **拔线后手机设置残留**：桌面模式中途断开时，下次连接会自动还原自由窗口设置；还原不会影响正在启动的桌面模式
- **断开设备后桌面模式窗口残留**：设备断开时自动关闭对应窗口

### 已受 #29 影响的手机如何恢复
升级不会自动还原旧版本留下的设置。请连接手机，在终端执行以下命令，然后重启手机：

```bash
adb shell settings delete global enable_taskbar
adb shell settings delete global enable_freeform_support
adb shell settings delete global force_resizable_activities
```

## [v1.9.2] - 2026-12-27

### 修复
- **手机相机预览兼容性与流畅度**：移除 `CameraWindow` 中硬编码的 `1920x1080` 分辨率限制，改为自动选择设备镜头支持的最佳分辨率，并切换为单槽 `renderLatest` 渲染以降低帧积压

## [v1.9.1] - 2026-12-27

### 新增
- **全新 macOS App 图标与自适应矢量菜单栏图标**：升级为深色磨砂玻璃 + Mac 窗口投屏光束 + 钛金属安卓手机图标，同步更新官网 Favicon / Logo；菜单栏图标改为自定义矢量模板，投屏中自动点亮状态指示
- **现代化设备首页与原生访达风格文件管理**：重构设备首页为微光渐变 Hero 设备卡（含实时投屏分辨率/FPS 与能力速览条）+ 2×2 Bento 功能网格；文件浏览器支持列表/图标网格双视图、默认隐藏 `.xxx` 系统目录（`⇧⌘.` 切换）、底部路径栏与上下文操作栏
- **跨端文件/图片复制粘贴**：相册与文件管理支持 `⌘C` 直接复制文件或原图到 Mac 剪贴板（可直接 `⌘V` 粘贴到访达、微信、飞书）；投屏窗口 `⇧⌘V` 支持直接粘贴 Mac 剪贴板中的图片/截图与文件到手机
- **一键复制/导出诊断报告**：设置 → 通用新增「诊断与日志」，支持一键复制脱敏诊断报告或导出日志包
- **免调试伴侣模式基础（Phase 1）**：新增 `CompanionKit` 与 `Android/` 伴侣 App 骨架，无线连接弹窗新增「免调试伴侣」二维码扫码与局域网 `_droidmirror._tcp` 发现页

### 修复
- **Mac 键盘打字失效**：修复 `MirrorEventView` 在点击画面或重新激活窗口后未恢复 `firstResponder` 导致键盘输入被丢弃的问题
- **Wi-Fi 投屏卡顿优化**：为 `VideoStream` / `AudioStream` 引入预读缓冲与零拷贝帧头解析，降低 Wi-Fi 拆包唤醒开销；Wi-Fi 正常出帧时跳过 3 秒一次的 `dumpsys power` 轮询，并区分 Wi-Fi / USB 默认码率与分辨率上限

## [v1.9.0] - 2026-12-27

### 新增
- **设备首页窗口（Device Home）与无线自动重连（#28，感谢 @bsythegreat）**：新增统一设备首页，支持选择连接方式、一键投屏、文件传输与相册浏览；无线端口变更后自动重新发现已配对端点，同一设备同时接入 USB 与 Wi-Fi 时优先使用 USB
- **手机相册浏览与原图/视频导出（#28）**：按可见区域按需加载缩略图，支持原图按需拉取（可取消与字节校验）与内置 `AVPlayerView` 视频预览
- **触控板导航手势、30 项应用内快捷键与手机应用搜索（#28）**：支持触控板滚动/多指导航、自定义快捷键映射及导出、快速搜索并启动手机应用
- **Metal 帧队列优化与实时流参数面板（#28）**：引入单槽 `DisplayMailbox` 与 `TextureLease` 防止帧积压与纹理提前回收，新增独立实时参数浮窗（分辨率、帧率、带宽、解码与 ADB 往返耗时）

### 修复
- **菜单栏弹窗外观与交互**：修复浅/深色背景下 `NSPopover` 外框发灰与文字对比度不足问题，为底部操作项增加可点击样式与悬停高亮，防止「停止投屏」按钮文字截断
- **投屏清晰度与默认参数**：恢复默认原生分辨率（`maxEdge = 0`）、60 FPS 与 8 Mbps 码率；Android 模拟器自动默认使用 H.264，避免软件 H.265 编码器被强制降级至 `230×512`
- **快捷键、连接与协议稳定性**：修复转发 `⌘` 组合键在 UHID 键盘上松开丢失导致的卡键问题、补齐 `WirelessBrowser` 释放清理并恢复 `_adb._tcp` 发现、修复 `SyncProtocol` 软链接上传与取消失步问题、加固 `MetalFrameRenderer` 线程安全并恢复启动时清理残留 `scrcpy-server`

## [v1.8.0] - 2026-12-17

### 新增
- **内置 `scrcpy-server` 升级至 `5.1`**：支持 4.x/5.x 新版流帧头协议（流内无感分辨率切换与 `VTDecoder` 自动重置）及 Android 17 兼容修复
- **桌面模式 Flex Virtual Display 动态缩放**：拖拽或平铺调整 Mac 桌面模式窗口大小后，自动按 Retina 实际像素动态调整 Android 虚拟屏分辨率
- **手机相机投屏（Phone Camera）**：菜单栏设备菜单新增「相机」入口，支持前后镜头切换、硬件闪光灯（Torch）、放大/缩小变焦、拍照截图、录屏与窗口置顶

### 修复
- **手机通知同步到 Mac 通知中心**：修复设置开关开启后未实时生效、未主动申请系统通知权限、同 `key` 聊天消息更新被去重吞掉，以及行内 `flags` 与历史区边界解析问题

## [v1.7.0] - 2026-12-15

### 新增
- **触控板双指捏合缩放**：在镜像窗口中直接使用 Mac 触控板双指缩放地图、相册与网页
- **镜像与桌面窗口直接拖拽传文件 / 装 APK**：将文件或 `.apk`/`.xapk` 直接拖到画面即可自动推送到手机 `Downloads`（并刷新相册）或自动安装，附带悬浮进度提示
- **手机通知同步到 Mac 通知中心**：在「设置 → 手机 → 通知」中开启后，手机新通知会实时转发到 macOS，点击通知可唤起镜像窗口并直达对应应用
- **双端音频播放 & 音频源选择**：新增「双端（Mac + 手机）」播放模式（Android 13+ `audio_dup`）以及 `自动 / 系统输出 / 应用播放 / 麦克风` 音频采集源切换
- **快捷控制面板补齐**：`⋯` 面板新增展开通知栏、音量+、音量− 按钮
- **断线自动重连**：USB 或 Wi-Fi 短暂抖动断流时自动退避重连，不再直接关闭镜像窗口

### 修复
- **桌面模式点击失灵与窗口缩放异常（#11）**：修复 `ACTION_UP` 释放时 `buttons` 未清除及 `MOVE`/`HOVER_MOVE` 误带 `actionButton` 的鼠标协议 Bug
- **切换音频输出设备后无声**：监听 `AVAudioEngineConfigurationChange`，插拔 AirPods 或切换输出设备后自动恢复音频播放

## [v1.6.2] - 2026-12-15

### 修复
- **镜像时 Mac 端无声（#23）**：修复 `AudioRenderer` 在 Opus 解码回调中误返回 EOF（`noErr` + 0 packets），导致 macOS AudioToolbox 解码器在首包后锁死、后续音频全部静默的问题
- **Mac 播放音频时误静音手机媒体音量（#23）**：不再在 Mac 音频模式下将手机媒体音量设为 0，避免 Pixel / AOSP 设备上 `REMOTE_SUBMIX` 采集到全静音数据
- 停止镜像会话时不再误报 `audio loop error (Code=3)`，并将音频渲染器的错误日志接入 `os.Logger` 以便排查

## [v1.6.1] - 2026-12-09

### 改进
- **用 Mac 输入法打中文**：Mac 切到拼音等输入法时，在镜像窗口和桌面模式里直接用 Mac 的候选框选词。中文粘贴到手机，英文、数字和符号逐键输入；Mac 切到 ABC 时按键照旧直接发给手机
- **镜像时不再弹出手机触摸键盘**：手机把 Mac 的键盘当作实体键盘，镜像期间屏幕键盘保持收起，结束镜像约 10 秒后恢复手机原来的设置；桌面模式里不显示手机键盘
- 内置 scrcpy-server 升级到 3.3.4

### 修复
- 桌面模式在第三方 App（如 Antigravity）里打中文看不到候选词

### 注意
- 镜像期间直接在手机上点输入框，也不会弹出触摸键盘
- 每次输入中文都会覆盖手机剪贴板里的内容

## [v1.6.0] - 2026-12-08

### 新增
- **镜像时保持手机唤醒**：镜像期间手机不会因息屏时间到而睡眠，结束镜像后恢复原来的息屏时间（设置 → 手机，可关闭）
- **在 Mac 上唤醒手机**：手机睡眠时，在镜像窗口点一下或按任意键即可唤醒
- **全新设置窗口**：侧栏布局，显示已连接的手机，画质预设（省电 / 均衡 / 最佳画质）；镜像窗口的 `⋯` 面板可直接打开设置
- **手机边框颜色**：设置 → 外观，8 种预设或自定义颜色，实时生效
- **桌面模式「更多」菜单**：截图、录屏、置顶、设置、退出桌面模式（#10）
- **桌面模式 UHID 鼠标（实验性）**：设置 → 镜像 → 桌面模式 → 鼠标输入（#11）

### 改进
- **桌面模式更清晰**：按窗口的实际像素渲染，文字不再又小又糊
- **桌面模式键盘**：改用虚拟硬件键盘，UU 远程等远程桌面应用可以正常输入；`⌘C` / `⌘V` / `⌘A` 等以 Ctrl 组合发送；支持 Home / End / Page Up / Page Down 和小键盘
- **滚动和拖动更跟手**：鼠标滚轮每格滚动一格，触控板与手指同步；拖动松手即停，不再甩出很远
- **内置 adb 升级到 37.0.3**：macOS 上不再使用 libusb（旧版在 USB 断开时会崩溃，所有镜像随之断开）；adb 意外退出后会自动重启
- **解码器**：修复解码器的竞态问题，每帧数据拷贝从 4 次降到 1 次
- 内置 adb / scrcpy-server 固定下载校验和；每个 PR 自动构建并运行测试

### 修复
- 桌面模式不再同时出现两个窗口（镜像窗口误切到桌面模式的虚拟屏）
- 折叠屏折叠或睡眠时，不再去镜像已关闭的内屏而一片黑
- 首次连接时画面比例不对、需要手动调整窗口大小
- USB 连接的手机掉线后会自动找回；开启了三星「锁定时阻止 USB」的手机会提示先解锁
- 设备不支持 H.265 编码时自动回退到 H.264，并显示 scrcpy-server 的报错原因（#8）
- 用任何方式关闭桌面模式窗口都会停止手机上的会话
- 应用的版本号此前一直显示为 1.0，现在与发布版本一致

## [v1.4.2] - 2026-06-30

### Fixed
- **ZTE F50 投屏修复**：v1.4.1 的音频降级只覆盖了 `audioUnavailable`（socket 超时），但实际设备上 scrcpy-server 会直接崩溃产生 `scrcpyProtocol` 错误。v1.4.2 扩大了降级范围：`audioUnavailable` 和 `scrcpyProtocol` 都会自动降级为无音频重试

## [v1.4.1] - 2026-06-29

### Fixed
- **无音频设备投屏失败修复**（#8）：当设备没有音频 HAL（如 ZTE F50）时，音频 socket 10 秒超时会导致整个投屏崩溃
  - 新增 `audioUnavailable` 错误类型，专门标识音频连接失败
  - 投屏启动失败时自动降级：`audio=true` 超时 → 清理旧进程 → `audio=false` 重试
  - 修复 `MirrorSession` launcher 引用时机，防止重试时旧 server 进程泄漏

## [v1.4.0] - 2026-06-29

### Changed
- **悬浮工具栏简化**：移除独立的文件/桌面按钮，只保留 `⋯` 按钮
- `⋯` 按钮悬停 250ms 自动弹出 More 面板（含文件、桌面、返回、主页、截图等全部操作）
- More 面板改为 4 列网格布局，更紧凑，宽度 340pt

## [v1.2.0] - 2026-06-29

### Added
- **中文本地化**：全部 UI 文本支持简体中文，系统语言为中文时自动显示
- **… 菜单悬停弹出**：菜单栏和镜像窗口中的 `…` 按钮支持鼠标悬停自动弹出
- **⌘. 快捷键**：在镜像窗口中按 `⌘.` 快速打开/关闭 More 操作面板
- 英文本地化（en）备用

### Changed
- 菜单栏 `…` 按钮由 Menu 改为 Popover，悬停 300ms 弹出
- 镜像窗口悬浮栏 `…` 按钮悬停 250ms 自动弹出 More 面板
- More 面板按钮文字支持本地化
- 设备数量显示正确处理单复数

## [v0.2.5] - 2026-06-24

### Added
- CHANGELOG.md for tracking release changes
- Automated release notes extraction from CHANGELOG

## [v0.2.4] - 2026-06-24

### Fixed
- Screen wake now uses `setScreenPowerMode(2)` instead of KEYCODE_POWER for proper screen control
- Device screen is truly off when mirroring starts (no rendering, saves battery)

### Added
- Max FPS support up to 120fps for high refresh rate devices (90Hz/120Hz)
- Updated settings description to mention high refresh rate support

## [v0.2.3] - 2026-06-24

### Fixed
- WiFi pairing fails on networks with IPv6 enabled
- mDNS discovery now filters out IPv6 addresses (adb pair/connect only supports IPv4)

## [v0.2.2] - 2026-06-24

### Fixed
- App version in "About" now matches GitHub Release version
- Settings window not opening from menu bar
- Added Official Website and GitHub Repository links to About menu

## [v0.2.1] - 2026-06-24

### Added
- About menu with version display
- Check for Updates link to GitHub Releases
- Official Website and GitHub Repository links
- Versioned DMG filename (e.g., `DroidMirroring-v0.2.1-universal.dmg`)

## [v0.2.0] - 2026-06-24

### Added
- Unified Logging (os.Logger) for all debug output
- Users can view logs via Console.app: `log show --predicate 'subsystem=="com.droidmirroring.app"'`
- Auto-retry with displayId=0 when launch fails (handles fold/rotation display cache issues)
- Improved error messages with device info and troubleshooting tips

## [v0.1.0] - 2026-06-23

### Initial Release
- Real-time screen mirroring via scrcpy (H.265/VideoToolbox)
- Desktop Mode (Samsung DeX, Android 14+ freeform)
- File Manager with image thumbnails
- USB and Wi-Fi (Android 11+) connection
- Screen recording
- Universal Binary (Apple Silicon + Intel)
- Phone-bezel window design with auto-hiding chrome
- Two-way clipboard sync
- Settings for codec, bitrate, FPS, screen off
