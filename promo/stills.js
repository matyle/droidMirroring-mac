// README images: the film's drawings composed as stills on a 1600×1000 stage (rendered at 1.5×).
import { cursor } from "./core.js";
import * as ui from "./ui.js";
import { desktopContent } from "./scenes.js";

const centreX = (1600 - ui.MIRROR_W) / 2;
const top = 40 + (960 - ui.MIRROR_H) / 2;

const compositions = {
  hero: () => ui.menuBar() + ui.mirrorWindow({ x: centreX, y: top, chrome: 1, screen: ui.homeScreen() }) + cursor(870, top + 34),
  typing: () => {
    const x = 480;
    return ui.menuBar() +
      ui.mirrorWindow({ x, y: top, screen: ui.notesScreen({ focused: true, caret: true }) }) +
      ui.candidates(x + 12 + 160, top + 60 + 318, ["你好世界", "你好", "拟好", "你"]) +
      ui.keycaps(x + 470, top + 520, [["j", 0], ["i", 0], ["e", 1]]);
  },
  desktop: () => ui.menuBar() + ui.desktopWindow({ x: 80, y: 70, w: 1440, h: 870, content: desktopContent(29.5) }),
  files: () =>
    ui.menuBar() + ui.filesWindow({ x: 90, y: 150, selected: 0, dragging: 0 }) +
    `<div style="position:absolute;left:1210px;top:380px;opacity:.92;transform:rotate(-4deg)">${ui.photo(0, 160, 114, 10)}<div style="margin-top:8px;font:600 18px var(--ui);color:#fff;text-align:center;text-shadow:0 1px 3px rgba(0,0,0,.5)">IMG_2041.jpg</div></div>` +
    cursor(1300, 450),
  settings: () =>
    ui.menuBar() + ui.settingsWindow({ x: 40, y: 95, scale: 0.95, bezel: "Blue" }) +
    ui.mirrorWindow({ x: 1185, y: 95, scale: 0.86, bezel: "#3E5F86", screen: ui.homeScreen() }),
  connect: () => ui.menuBar() + ui.mirrorWindow({ x: centreX, y: top, noPill: true, screen: ui.waitingScreen() }),
};

const still = document.getElementById("still");
window.STILLS = {
  names: Object.keys(compositions),
  ready: document.fonts.ready,
  async show(name) {
    still.innerHTML = compositions[name]();
    await Promise.all([...still.querySelectorAll("img")].map((img) => img.decode().catch(() => {})));
  },
};
if (!new URLSearchParams(location.search).has("render")) window.STILLS.show(location.hash.slice(1) || "hero");
