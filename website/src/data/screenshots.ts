// Every screenshot on the site is resolved here, so swapping image sources is a one-file change.
//
// To switch to local files: drop hero.png, mirror.png, desktop.png, files.png, settings.png and
// waiting.png into website/public/screenshots/, then set USE_LOCAL_SCREENSHOTS to true.
export const USE_LOCAL_SCREENSHOTS = false;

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

// Width/height are for the remote images; update them along with the switch if the new files differ.
const entries = {
  hero: {
    local: "hero.png",
    remote: `${remote}/iShot_2026-06-23_11.17.49.73um5uxml4.webp`,
    alt: "An Android phone mirrored in a window on the Mac desktop, next to the DroidMirroring file browser",
    caption: "Your phone and its files, side by side on the Mac",
    width: 3294,
    height: 2304,
  },
  mirror: {
    local: "mirror.png",
    remote: `${remote}/iShot_2026-06-23_16.04.36.9rk2gbyho4.png`,
    alt: "An Android lock screen mirrored in a phone-shaped window on a MacBook",
    caption: "Mirror mode: a phone-shaped window that stays out of your way",
    width: 4400,
    height: 2700,
  },
  desktop: {
    local: "desktop.png",
    remote: `${remote}/iShot_2026-06-23_15.53.05.7ehfz47j7r.webp`,
    alt: "Samsung DeX desktop running in a large DroidMirroring window on a MacBook",
    caption: "Desktop mode: Samsung DeX or Android 14+ freeform in a Mac window",
    width: 4400,
    height: 2700,
  },
  files: {
    local: "files.png",
    remote: `${remote}/iShot_2026-06-23_11.17.49.73um5uxml4.webp`,
    alt: "The DroidMirroring file browser listing folders on the phone's internal storage",
    caption: "File manager: browse storage, drag files in and out, install APKs",
    width: 3294,
    height: 2304,
  },
  settings: {
    local: "settings.png",
    remote: `${remote}/iShot_2026-06-23_11.14.36.7snvpvl1o5.webp`,
    alt: "Android quick settings panel opened inside the mirrored phone window",
    caption: "Full control: pull down quick settings with your trackpad",
    width: 3522,
    height: 2302,
  },
  waiting: {
    local: "waiting.png",
    remote: `${remote}/iShot_2026-06-23_16.11.49.4xv7k7mpkq.png`,
    alt: "DroidMirroring window showing No Device Connected with an Add Wireless Device button",
    caption: "Waiting for a device: plug in over USB or add one over Wi-Fi",
    width: 4400,
    height: 2700,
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
