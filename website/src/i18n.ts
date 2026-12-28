// All page copy, per language. Chinese lives at /, English at /en/.
// Strings that go through set:html may contain markup; everything else is plain text.

export const langs = ["en", "zh"] as const;
export type Lang = (typeof langs)[number];

/** Origin the site is built for, from astro.config.mjs (no base path). */
export const site = import.meta.env.SITE;

/**
 * Prefixes a root-relative path ("/video/x.mp4") with the deploy's base path, so links and
 * assets work when the site is served from a sub-path such as GitHub Pages' /droidMirroring-mac/.
 */
export const withBase = (path: string) => `${import.meta.env.BASE_URL.replace(/\/$/, "")}${path}`;
export const repo = "https://github.com/matyle/droidMirroring-mac";
// releases/latest/download/<name> redirects straight to the file; release.yml uploads this fixed name.
export const download = `${repo}/releases/latest/download/DroidMirroring-universal.dmg`;

export const homePath = (lang: Lang) => withBase(lang === "zh" ? "/" : `/${lang}/`);

type Feature = { id: string; title: string; body: string };
type Faq = { q: string; a: string };

const en = {
  htmlLang: "en",
  title: "DroidMirroring: mirror and control Android from your Mac",
  description:
    "Free, open-source macOS app that mirrors and controls your Android phone over USB or Wi-Fi. Low latency, keyboard and mouse, file manager, desktop mode. Built on scrcpy.",
  skip: "Skip to content",
  homeLabel: "DroidMirroring home",
  nav: { features: "Features", screens: "Screenshots", install: "Install", faq: "FAQ", sponsor: "Sponsor" },
  navLabel: "Sections",
  githubLabel: "DroidMirroring on GitHub",
  themeLabel: "Switch color theme",
  switchLang: { label: "中文", title: "切换到中文", hreflang: "zh-CN", to: "zh" as Lang },
  heroTitle: "Your Android, in&nbsp;a&nbsp;Mac&nbsp;window.",
  lede: "DroidMirroring shows your Android phone on your Mac and lets you use it with your keyboard and mouse. Free and open source, built on scrcpy.",
  downloadBtn: "Download for macOS",
  sourceBtn: "View source on GitHub",
  releaseBadgeAlt: "Latest release version",
  releaseNote: "Universal DMG ·",
  allVersions: "all versions",
  specs: [
    ["Requires", "macOS 15 Sequoia or later"],
    ["Runs on", "Apple Silicon and Intel"],
    ["Connects", "USB, or Wi-Fi on Android 11+"],
    ["License", "Apache-2.0, free"],
  ],
  video: withBase("/video/promo-en.mp4"),
  videoLabel:
    "A 40-second tour: plug in, control the phone, type with the Mac keyboard, desktop mode and file transfer",
  featuresTitle: "Everything on the phone, without picking it up.",
  featuresLede: "The app turns scrcpy's proven protocol into a native macOS app. No Terminal, no setup scripts.",
  features: [
    {
      id: "mirror",
      title: "Real-time mirroring",
      body: "H.265 decoded by VideoToolbox and drawn with Metal, with under 80 ms latency. Up to 120 fps on high refresh rate phones, in a phone-shaped window whose controls hide until you need them.",
    },
    {
      id: "desktop",
      title: "Desktop mode",
      body: "Open Samsung DeX, or Android 14+ freeform windows, on a virtual display that resizes with its Mac window.",
    },
    {
      id: "files",
      title: "File manager",
      body: "Browse phone storage with image thumbnails. Drop files onto the mirror window to send them, or drop an APK to install it.",
    },
    {
      id: "input",
      title: "Keyboard, mouse and trackpad",
      body: "Click, scroll, swipe and pinch to zoom. Type with your Mac's input method, Chinese included. Copy on one side, paste on the other.",
    },
    {
      id: "notify",
      title: "Notifications on the Mac",
      body: "Phone notifications appear in the macOS Notification Center. Click one to open that app in the mirror window.",
    },
    {
      id: "camera",
      title: "Phone camera",
      body: "Use the phone's front or back camera in a Mac window, with zoom, torch, photos and recording.",
    },
    {
      id: "audio",
      title: "Audio, your way",
      body: "Hear the phone on the Mac, on the phone, or both. Capture system output, a single app or the microphone.",
    },
    {
      id: "connect",
      title: "USB or Wi-Fi",
      body: "Plug in a cable and go, or pair an Android 11+ phone over Wi-Fi with a pairing code. Brief drops reconnect on their own.",
    },
    { id: "record", title: "Screen recording", body: "Record the phone screen straight to an MP4 file on your Mac." },
    { id: "universal", title: "Universal binary", body: "One download that runs natively on Apple Silicon and Intel Macs." },
  ] as Feature[],
  screensTitle: "See it on the desktop.",
  screensLede: "Click any screenshot to open it full size.",
  installTitle: "Install in four steps.",
  installLede: "About five minutes, most of it on the phone.",
  steps: {
    downloadTitle: "Download and install",
    downloadBody: `Get <a href="${download}">the latest DMG</a>, open it and drag DroidMirroring into Applications. It needs macOS 15 or later.`,
    firstLaunchTitle: "Allow the first launch",
    firstLaunchBody:
      "The app isn't notarized, so macOS blocks it the first time. Double-click it once, then open <b>System Settings → Privacy &amp; Security</b>, scroll down, click <b>Open Anyway</b> and confirm.",
    debugTitle: "Turn on USB debugging",
    debugBody:
      "On the phone, go to <b>Settings → About phone</b> and tap <b>Build number</b> seven times. Then turn on <b>USB debugging</b> in <b>Developer options</b>.",
    debugNote:
      "Xiaomi, Redmi or POCO: also turn on <b>USB debugging (Security settings)</b>, or you won't be able to click or type.",
    connectTitle: "Connect",
    connectBody:
      "Plug in a USB cable and tap <b>Allow</b> on the phone. For Wi-Fi, choose to pair a wireless device in the app and enter the pairing code; both devices need to be on the same network.",
  },
  faqTitle: "Questions",
  faqLede: `Not covered here? <a href="${repo}/issues">Open an issue</a> on GitHub.`,
  faq: [
    {
      q: "Why does macOS say the app can't be opened?",
      a: `The app isn't notarized by Apple, so macOS blocks it the first time. Open <b>System Settings → Privacy &amp; Security</b>, scroll down, click <b>Open Anyway</b> and confirm. You only need to do this once. See <a href="#install">Install</a> for screenshots.`,
    },
    {
      q: "Device not detected?",
      a: `Make sure USB debugging is turned on, and try a different USB cable. To check the connection itself, run <code>adb devices</code> in Terminal.`,
    },
    { q: "Mirroring is laggy?", a: `Use a USB connection instead of Wi-Fi, or lower the device screen resolution.` },
    {
      q: "I can see the screen, but the mouse and keyboard don't work.",
      a: `On <b>Xiaomi, Redmi and POCO</b> phones, also turn on <b>USB debugging (Security settings)</b> in Developer options, in addition to regular USB debugging. It lets ADB simulate touch and keyboard input; without it, mirroring works but you can't click or type. This applies to USB and Wi-Fi connections. Reconnect the device after enabling it.`,
    },
    {
      q: "Which Android versions do I need?",
      a: `Wi-Fi pairing needs Android 11 or later. Desktop mode needs Samsung DeX or Android 14+ freeform support. Everything else works over USB with USB debugging enabled.`,
    },
    {
      q: "Is it free? Can I build it myself?",
      a: `Yes to both. DroidMirroring is open source under the Apache License 2.0. To build from source you need Xcode and <code>xcodegen</code>; the steps are in <a href="${repo}/blob/main/docs/BUILDING.md">docs/BUILDING.md</a>.`,
    },
    {
      q: "Can I connect without Developer Options, or use my phone as a Mac voice mic, trackpad and fingerprint unlocker?",
      a: `DroidMirroring focuses strictly on open-source ADB screen mirroring. If you prefer <b>zero Developer Options</b> (1-tap Wi-Fi QR pairing) and want offline GPU Whisper voice typing, a 48 kHz virtual mic, a 120 Hz wireless trackpad, Bluetooth fingerprint Mac unlock, and zero-ADB original photo copy (<code>⌘C</code>), check out the full <a href="https://kodapad.kinboard.top"><b>KodaPad</b></a> suite or download the Companion edition from the App Store.`,
    },
  ] as Faq[],
  closer: "Put your phone down. Use it from the Mac.",
  footerAbout: `Open-source Android mirroring for macOS, licensed under <a href="${repo}/blob/main/LICENSE">Apache-2.0</a>.`,
  footerLabel: "Project links",
  footer: { releases: "Releases", changelog: "Changelog", issues: "Issues" },
  credits:
    'Built on <a href="https://github.com/Genymobile/scrcpy">scrcpy</a> by Genymobile and <a href="https://developer.android.com/tools/adb">adb</a> by Google, both under the Apache License 2.0; scrcpy-server.jar is bundled under its terms. Android is a trademark of Google LLC. DroidMirroring is not affiliated with Apple, Google or Genymobile.',
  sponsor: {
    title: "Keep it free.",
    lede: "DroidMirroring is free and always will be. If it saves you time, a tip helps cover the server and the AI tokens that go into each release.",
    wechat: "WeChat Pay",
    wechatAlt: "WeChat Pay tip QR code",
    alipay: "Alipay",
    alipayAlt: "Alipay tip QR code",
    crypto: "Crypto",
    networkLabel: "Network",
    networkNote: (networks: string[]) =>
      `Send only on ${networks.slice(0, -1).join(", ")} or ${networks.at(-1)}. Any other network loses the funds.`,
    qrAlt: (label: string) => `${label} address QR code`,
    copy: "Copy address",
    copied: "Copied",
    copyFailed: "Couldn't copy; select the address instead",
    card: "Card or PayPal",
    cardBody: "One-off or monthly, through a sponsor page. The Sponsor button on GitHub goes here too.",
    whyTitle: "Where the money goes",
    whyBody: "Website hosting and downloads, test phones, and development. The app is built with AI coding tools, so most of the development cost is AI tokens. No feature needs a tip, now or later.",
    // International options first for English readers.
    order: ["link", "crypto", "wechat", "alipay"] as SponsorCard[],
  },
};

export type SponsorCard = "wechat" | "alipay" | "crypto" | "link";
export type Strings = typeof en;

const zh: Strings = {
  htmlLang: "zh-CN",
  title: "DroidMirroring：在 Mac 上镜像和操控安卓手机",
  description:
    "免费开源的 macOS 应用，通过 USB 或 Wi-Fi 镜像并操控安卓手机。低延迟、键盘鼠标、文件管理、桌面模式。基于 scrcpy。",
  skip: "跳到正文",
  homeLabel: "DroidMirroring 首页",
  nav: { features: "功能", screens: "截图", install: "安装", faq: "常见问题", sponsor: "赞赏" },
  navLabel: "页面导航",
  githubLabel: "DroidMirroring 的 GitHub 仓库",
  themeLabel: "切换深浅色",
  switchLang: { label: "EN", title: "Switch to English", hreflang: "en", to: "en" },
  heroTitle: "安卓手机，<br />装进 Mac 窗口。",
  lede: "DroidMirroring 把安卓手机的画面显示在 Mac 上，用键盘鼠标直接操作。免费开源，基于 scrcpy。",
  downloadBtn: "下载 macOS 版",
  sourceBtn: "在 GitHub 查看源码",
  releaseBadgeAlt: "最新版本号",
  releaseNote: "通用 DMG ·",
  allVersions: "历史版本",
  specs: [
    ["系统要求", "macOS 15 Sequoia 或更高"],
    ["芯片", "Apple Silicon 与 Intel"],
    ["连接", "USB，或 Android 11+ 的 Wi-Fi"],
    ["许可证", "Apache-2.0，免费"],
  ],
  video: withBase("/video/promo-zh.mp4"),
  videoLabel: "40 秒演示：插线连接、操控手机、用 Mac 键盘打字、桌面模式和传文件",
  featuresTitle: "手机上的事，不用拿起手机。",
  featuresLede: "把 scrcpy 久经验证的协议做成原生 macOS 应用。不用开终端，不用跑脚本。",
  features: [
    {
      id: "mirror",
      title: "实时镜像",
      body: "VideoToolbox 硬解 H.265、Metal 渲染，延迟低于 80 ms。高刷手机最高 120 fps；手机形状的窗口，控制按钮用到时才出现。",
    },
    { id: "desktop", title: "桌面模式", body: "在虚拟显示器上打开 Samsung DeX 或 Android 14+ 自由窗口，分辨率随 Mac 窗口缩放。" },
    { id: "files", title: "文件管理", body: "浏览手机存储，带图片缩略图。把文件拖到镜像窗口即可传到手机，拖入 APK 直接安装。" },
    {
      id: "input",
      title: "键盘、鼠标、触控板",
      body: "点击、滚动、滑动、双指缩放。用 Mac 自己的输入法打中文。一边复制，另一边粘贴。",
    },
    { id: "notify", title: "通知同步到 Mac", body: "手机通知出现在 macOS 通知中心，点一下就在镜像窗口里打开对应应用。" },
    { id: "camera", title: "手机相机", body: "在 Mac 窗口里用手机前后摄像头，支持变焦、闪光灯、拍照和录像。" },
    { id: "audio", title: "声音随你放", body: "在 Mac、手机或两边同时播放；音源可选系统输出、单个应用或麦克风。" },
    { id: "connect", title: "USB 或 Wi-Fi", body: "插线即用，或用配对码无线连接 Android 11+ 手机。短暂断线会自动重连。" },
    { id: "record", title: "录屏", body: "把手机画面直接录成 Mac 上的 MP4 文件。" },
    { id: "universal", title: "通用二进制", body: "一个安装包，Apple Silicon 和 Intel Mac 都原生运行。" },
  ],
  screensTitle: "在桌面上看看。",
  screensLede: "点击任意截图查看大图。",
  installTitle: "四步装好。",
  installLede: "大约五分钟，多数时间花在手机设置上。",
  steps: {
    downloadTitle: "下载安装",
    downloadBody: `下载<a href="${download}">最新 DMG</a>，打开后把 DroidMirroring 拖进「应用程序」。需要 macOS 15 或更高版本。`,
    firstLaunchTitle: "允许首次打开",
    firstLaunchBody:
      "应用没有经过苹果公证，macOS 会拦下第一次打开。先双击打开一次，再到<b>系统设置 → 隐私与安全性</b>，往下滚，点<b>仍要打开</b>并确认。",
    debugTitle: "打开 USB 调试",
    debugBody: "在手机上进入<b>设置 → 关于手机</b>，连点<b>版本号</b>七次，再到<b>开发者选项</b>里打开<b>USB 调试</b>。",
    debugNote: "小米、红米、POCO：还要打开<b>USB 调试（安全设置）</b>，否则点不了也打不了字。",
    connectTitle: "连接",
    connectBody:
      "插上 USB 线，在手机上点<b>允许</b>。用 Wi-Fi 的话，在应用里选择配对无线设备并输入配对码；手机和 Mac 要在同一个网络。",
  },
  faqTitle: "常见问题",
  faqLede: `这里没有？去 GitHub <a href="${repo}/issues">提个 issue</a>。`,
  faq: [
    {
      q: "macOS 提示应用无法打开？",
      a: `应用没有经过苹果公证，macOS 会拦下第一次打开。打开<b>系统设置 → 隐私与安全性</b>，往下滚，点<b>仍要打开</b>并确认。只需要做一次。截图见<a href="#install">安装</a>。`,
    },
    { q: "识别不到手机？", a: `确认已打开 USB 调试，换一根数据线试试。要检查连接本身，可以在终端运行 <code>adb devices</code>。` },
    { q: "镜像卡顿？", a: `用 USB 代替 Wi-Fi，或者调低手机的屏幕分辨率。` },
    {
      q: "能看到画面，但鼠标键盘没反应。",
      a: `<b>小米、红米、POCO</b> 手机除了普通的 USB 调试，还要在开发者选项里打开<b>USB 调试（安全设置）</b>。它允许 ADB 模拟触摸和键盘输入；不开的话能镜像，但点不了也打不了字。USB 和 Wi-Fi 连接都一样。打开后重新连接手机。`,
    },
    {
      q: "需要什么安卓版本？",
      a: `Wi-Fi 配对需要 Android 11 或更高。桌面模式需要 Samsung DeX 或 Android 14+ 自由窗口。其他功能只要打开 USB 调试、用 USB 连接即可。`,
    },
    {
      q: "免费吗？能自己编译吗？",
      a: `都可以。DroidMirroring 以 Apache License 2.0 开源。从源码编译需要 Xcode 和 <code>xcodegen</code>，步骤见 <a href="${repo}/blob/main/docs/BUILDING.md">docs/BUILDING.md</a>。`,
    },
    {
      q: "不想开开发者选项 / USB 调试，或者想用离线语音输入、无线触控板和手机指纹解锁 Mac？",
      a: `DroidMirroring 专注于纯粹开源的 ADB 屏幕镜像。如果你不方便开启开发者选项（如受银行/企业应用限制），或者需要<b>免调试扫码直连、本地 GPU Whisper 语音打字、48 kHz 虚拟麦克风、120 Hz 无线触控板、蓝牙指纹一键解锁 Mac 与免调试相册 <code>⌘C</code> 原片直拷</b>，可以直接前往 <a href="https://kodapad.kinboard.top"><b>kodapad.kinboard.top</b></a> 购买 <b>KodaPad 完整版</b>，或在应用商店下载伴侣版。`,
    },
  ],
  closer: "放下手机，在 Mac 上用它。",
  footerAbout: `开源的 macOS 安卓镜像工具，以 <a href="${repo}/blob/main/LICENSE">Apache-2.0</a> 许可发布。`,
  footerLabel: "项目链接",
  footer: { releases: "版本发布", changelog: "更新日志", issues: "问题反馈" },
  credits:
    '基于 Genymobile 的 <a href="https://github.com/Genymobile/scrcpy">scrcpy</a> 和 Google 的 <a href="https://developer.android.com/tools/adb">adb</a>，两者均以 Apache License 2.0 发布；scrcpy-server.jar 按其条款随应用分发。Android 是 Google LLC 的商标。DroidMirroring 与 Apple、Google、Genymobile 均无关联。',
  sponsor: {
    title: "让它一直免费。",
    lede: "DroidMirroring 免费，以后也是。如果它帮你省了时间，赞赏可以帮忙分担服务器费用和每个版本消耗的 AI token。",
    wechat: "微信",
    wechatAlt: "微信赞赏码",
    alipay: "支付宝",
    alipayAlt: "支付宝收款码",
    crypto: "加密货币",
    networkLabel: "网络",
    networkNote: (networks: string[]) => `只支持 ${networks.join("、")} 网络，转到其他网络的资金无法找回。`,
    qrAlt: (label: string) => `${label} 地址二维码`,
    copy: "复制地址",
    copied: "已复制",
    copyFailed: "复制失败，请手动选中地址",
    card: "银行卡 / PayPal",
    cardBody: "通过赞助平台一次性或按月支持。GitHub 仓库的 Sponsor 按钮也指向这里。",
    whyTitle: "钱用在哪",
    whyBody: "官网和下载服务器、测试手机，以及开发成本：应用现在主要用 AI 编程工具开发，开发成本的大头是 AI token。任何功能都不需要赞赏才能用，以后也不会。",
    order: ["wechat", "alipay", "crypto", "link"],
  },
};

export const strings: Record<Lang, Strings> = { en, zh };
