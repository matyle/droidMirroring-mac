// Every screenshot on the site is resolved here, so swapping image sources is a one-file change.
//
// The local images in website/public/screenshots/ are drawn from the app's layout by promo/
// (`node render.mjs stills en`), except hero and files: those are real window captures of the
// app mirroring an Android emulator, English UI on both languages. The README uses the same files. The remote ones are the June
// 2026 screenshots, kept for switching back.
import { withBase, type Lang } from "../i18n";

export const USE_LOCAL_SCREENSHOTS = true;

const remote = "https://github.com/matyle/picx-images-hosting/raw/master";

export type Screenshot = {
  /** Resolved URL, local or remote depending on USE_LOCAL_SCREENSHOTS. */
  src: string;
  alt: string;
  caption: string;
  /** Intrinsic size, used for width/height attributes to avoid layout shift. */
  width: number;
  height: number;
};

type Copy = Pick<Screenshot, "alt" | "caption">;
type Entry = Omit<Screenshot, "src"> & { local: string; remote: string; zh: Copy };

/** Chinese pages use the zh/ renders of the same local images; the remote ones exist only in English. */
const pick =
  (lang: Lang) =>
  ({ local, remote: remoteSrc, zh, ...rest }: Entry): Screenshot => ({
    ...rest,
    ...(lang === "zh" ? zh : {}),
    src: USE_LOCAL_SCREENSHOTS ? withBase(`/screenshots/${lang === "zh" ? "zh/" : ""}${local}`) : remoteSrc,
  });

// Width/height are for the local images (2400×1500); the remote ones differ.
const entries = {
  hero: {
    local: "hero.webp",
    zh: { alt: "镜像在 Mac 桌面上一个手机形状窗口里的安卓主屏幕", caption: "你的手机，在 Mac 的一个窗口里" },
    remote: `${remote}/iShot_2026-06-23_11.17.49.73um5uxml4.webp`,
    alt: "An Android home screen mirrored in a phone-shaped DroidMirroring window on the Mac desktop",
    caption: "Your phone in a Mac window",
    width: 2400,
    height: 1500,
  },
  mirror: {
    local: "mirror.webp",
    zh: { alt: "镜像手机里打开一条笔记，Mac 的拼音候选框给出「你好世界」", caption: "用 Mac 自己的输入法打中文" },
    remote: `${remote}/iShot_2026-06-23_16.04.36.9rk2gbyho4.png`,
    alt: "A note open in the mirrored phone, with the Mac's Pinyin candidate list offering 你好世界",
    caption: "Type with the Mac's own input method, Chinese included",
    width: 2400,
    height: 1500,
  },
  desktop: {
    local: "desktop.webp",
    zh: { alt: "桌面模式窗口里，笔记和浏览器各开成一个独立的安卓窗口", caption: "桌面模式：Samsung DeX 或 Android 14+ 自由窗口，装在 Mac 窗口里" },
    remote: `${remote}/iShot_2026-06-23_15.53.05.7ehfz47j7r.webp`,
    alt: "Desktop mode window with a Notes app and a browser open as separate Android windows",
    caption: "Desktop mode: Samsung DeX or Android 14+ freeform in a Mac window",
    width: 2400,
    height: 1500,
  },
  files: {
    local: "files.webp",
    zh: { alt: "DroidMirroring 文件浏览器显示手机内部存储的文件夹列表", caption: "文件管理：浏览存储、双向拖放、安装 APK" },
    remote: `${remote}/iShot_2026-06-23_11.17.49.73um5uxml4.webp`,
    alt: "The DroidMirroring file browser listing the folders in the phone's internal storage",
    caption: "File manager: browse storage, drag files in and out, install APKs",
    width: 2400,
    height: 1500,
  },
  settings: {
    local: "settings.webp",
    zh: { alt: "DroidMirroring 设置的外观页选中了蓝色边框，旁边是蓝色边框的镜像窗口", caption: "设置：画质预设、边框颜色、手机选项" },
    remote: `${remote}/iShot_2026-06-23_11.14.36.7snvpvl1o5.webp`,
    alt: "DroidMirroring Settings on the Appearance page with the blue bezel picked, next to a mirror window with a blue bezel",
    caption: "Settings: quality presets, bezel colors and phone options",
    width: 2400,
    height: 1500,
  },
  waiting: {
    local: "waiting.webp",
    zh: { alt: "DroidMirroring 窗口显示「未连接设备」和「添加无线设备」按钮", caption: "等待设备：插 USB 线，或通过 Wi-Fi 添加" },
    remote: `${remote}/iShot_2026-06-23_16.11.49.4xv7k7mpkq.png`,
    alt: "DroidMirroring window showing No Device Connected with an Add Wireless Device button",
    caption: "Waiting for a device: plug in over USB or add one over Wi-Fi",
    width: 2400,
    height: 1500,
  },
} satisfies Record<string, Entry>;

export type Screens = { hero: Screenshot; gallery: Screenshot[]; firstLaunch: Screenshot[] };

export const screensFor = (lang: Lang): Screens => {
  const hero = pick(lang)(entries.hero);
  return {
    hero,
    // Any entry identical to the hero image is skipped so it never appears twice.
    gallery: [entries.mirror, entries.desktop, entries.files, entries.settings, entries.waiting]
      .map(pick(lang))
      .filter((shot) => shot.src !== hero.src),
    firstLaunch: Object.values(firstLaunch).map(({ zh, ...shot }) => (lang === "zh" ? { ...shot, ...zh } : shot)),
  };
};

/** macOS Gatekeeper dialogs for the first-launch steps, English macOS only; no local replacements are planned. */
const firstLaunch = {
  blocked: {
    src: `${remote}/iShot_2026-06-23_14.14.50.92qsw7j4ek.webp`,
    alt: "macOS warning dialog saying DroidMirroring cannot be opened",
    caption: "The first launch is blocked",
    zh: { alt: "macOS 警告对话框：无法打开 DroidMirroring", caption: "首次打开被拦下" },
    width: 1484,
    height: 1048,
  },
  openAnyway: {
    src: `${remote}/iShot_2026-06-23_14.15.07.3nsads3z0u.webp`,
    alt: "System Settings, Privacy and Security pane, with the Open Anyway button for DroidMirroring",
    caption: "Privacy & Security, then Open Anyway",
    zh: { alt: "系统设置的隐私与安全性面板，DroidMirroring 的「仍要打开」按钮", caption: "隐私与安全性 → 仍要打开" },
    width: 1518,
    height: 2152,
  },
} satisfies Record<string, Screenshot & { zh: Copy }>;
