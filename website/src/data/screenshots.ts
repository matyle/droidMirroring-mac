// Every screenshot on the site is resolved here, so swapping image sources is a one-file change.
//
// The local images in website/public/screenshots/ are drawn from the app's layout by promo/
// (`node render.mjs stills en`); the README uses the same files. The remote ones are the June
// 2026 screenshots, kept for switching back.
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

type Entry = Omit<Screenshot, "src"> & { local: string; remote: string };

const pick = ({ local, remote: remoteSrc, ...rest }: Entry): Screenshot => ({
  ...rest,
  src: USE_LOCAL_SCREENSHOTS ? `/screenshots/${local}` : remoteSrc,
});

// Width/height are for the local images (2400×1500); the remote ones differ.
const entries = {
  hero: {
    local: "hero.webp",
    remote: `${remote}/iShot_2026-06-23_11.17.49.73um5uxml4.webp`,
    alt: "An Android home screen mirrored in a phone-shaped DroidMirroring window on the Mac desktop",
    caption: "Your phone in a Mac window",
    width: 2400,
    height: 1500,
  },
  mirror: {
    local: "mirror.webp",
    remote: `${remote}/iShot_2026-06-23_16.04.36.9rk2gbyho4.png`,
    alt: "A note open in the mirrored phone, with the Mac's Pinyin candidate list offering 你好世界",
    caption: "Type with the Mac's own input method, Chinese included",
    width: 2400,
    height: 1500,
  },
  desktop: {
    local: "desktop.webp",
    remote: `${remote}/iShot_2026-06-23_15.53.05.7ehfz47j7r.webp`,
    alt: "Desktop mode window with a Notes app and a browser open as separate Android windows",
    caption: "Desktop mode: Samsung DeX or Android 14+ freeform in a Mac window",
    width: 2400,
    height: 1500,
  },
  files: {
    local: "files.webp",
    remote: `${remote}/iShot_2026-06-23_11.17.49.73um5uxml4.webp`,
    alt: "The DroidMirroring file browser showing the phone's camera folder, with a photo dragged out to the Mac",
    caption: "File manager: browse storage, drag files in and out, install APKs",
    width: 2400,
    height: 1500,
  },
  settings: {
    local: "settings.webp",
    remote: `${remote}/iShot_2026-06-23_11.14.36.7snvpvl1o5.webp`,
    alt: "DroidMirroring Settings on the Appearance page with the blue bezel picked, next to a mirror window with a blue bezel",
    caption: "Settings: quality presets, bezel colors and phone options",
    width: 2400,
    height: 1500,
  },
  waiting: {
    local: "waiting.webp",
    remote: `${remote}/iShot_2026-06-23_16.11.49.4xv7k7mpkq.png`,
    alt: "DroidMirroring window showing No Device Connected with an Add Wireless Device button",
    caption: "Waiting for a device: plug in over USB or add one over Wi-Fi",
    width: 2400,
    height: 1500,
  },
} satisfies Record<string, Entry>;

export const hero = pick(entries.hero);

/** Gallery order. Any entry identical to the hero image is skipped so it never appears twice. */
export const gallery: Screenshot[] = [
  entries.mirror,
  entries.desktop,
  entries.files,
  entries.settings,
  entries.waiting,
]
  .map(pick)
  .filter((shot) => shot.src !== hero.src);

/** macOS Gatekeeper dialogs for the first-launch steps. No local replacements are planned. */
export const firstLaunch = {
  blocked: {
    src: `${remote}/iShot_2026-06-23_14.14.50.92qsw7j4ek.webp`,
    alt: "macOS warning dialog saying DroidMirroring cannot be opened",
    caption: "The first launch is blocked",
    width: 1484,
    height: 1048,
  },
  openAnyway: {
    src: `${remote}/iShot_2026-06-23_14.15.07.3nsads3z0u.webp`,
    alt: "System Settings, Privacy and Security pane, with the Open Anyway button for DroidMirroring",
    caption: "Privacy & Security, then Open Anyway",
    width: 1518,
    height: 2152,
  },
} satisfies Record<string, Screenshot>;
