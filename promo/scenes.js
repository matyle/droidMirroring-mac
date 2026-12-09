// Scenes 2–6 as one continuous world: every element's state is a function of the film's
// absolute time `t` in seconds, so the window, pointer and phone carry across scene cuts.
import { T, prog, ease, lerp, clamp, path, cursor, clickAt } from "./core.js";
import * as ui from "./ui.js";

const { MIRROR_W, MIRROR_H, SCREEN_W } = ui;
const CY = 470; // mirror window centre line
const mirrorX = (t) => lerp(820, 960, ease.inOut(prog(t, 8.4, 9.2))) - MIRROR_W / 2;
const mirrorTop = CY - MIRROR_H / 2;
/** Top-left of the phone screen on the stage while the mirror window is centred. */
const SX = 960 - MIRROR_W / 2 + 12;
const SY = mirrorTop + 48 + 12;

// Layout facts the pointer aims at (screen coordinates, fixed in style.css).
const homeTile = (i) => ({ x: SX + 18 + 81 * (i % 4) + 40.5, y: SY + 380 + 100 * Math.floor(i / 4) + 28 });
const SETTINGS_SCROLL = 180;
const settingsRowY = (row) => SY + 256 + 70 * row + 35 - SETTINGS_SCROLL;
const NOTE_BODY = { x: SX + 180, y: SY + 300 };
const POP_TOP = mirrorTop + 60;
const POP_LEFT = 960 - 255;
const desktopTile = { x: POP_LEFT + 18 + 54.75, y: POP_TOP + 18 + 99 + 33 };

const DESK = { x: 320, y: 48, w: 1280, h: 818 };
const FILES = { x: 150, y: 110 };
const fileRow0 = { x: FILES.x + 230 + 140, y: FILES.y + 60 + 47 + 40 + 31 };
const DROP = { x: 1560, y: 420 };

const settingsTap = homeTile(4);
const notesTap = homeTile(5);
const pointer = [
  [9.2, 1500, 760], [10.05, settingsTap.x, settingsTap.y],
  [10.9, 1010, 560], [12.5, 1010, 560], [12.75, 1000, settingsRowY(2)],
  [14.1, SX + 8, 520], [14.75, SX + 230, 520],
  [15.35, 960, SY + 760], [15.6, 960, SY + 760], [16.0, 960, SY + 560],
  [16.35, notesTap.x, notesTap.y], [17.2, NOTE_BODY.x, NOTE_BODY.y],
  [22.9, NOTE_BODY.x + 40, NOTE_BODY.y + 40],
  [23.6, 1000, mirrorTop + 26], [23.85, 960, mirrorTop + 24],
  [24.55, desktopTile.x, desktopTile.y],
  [27.3, DESK.x + 900, DESK.y + 60 + 150 + 22], [27.7, DESK.x + 900, DESK.y + 60 + 150 + 22], [28.8, DESK.x + 1010, DESK.y + 60 + 210 + 22],
  [30.6, 700, 600], [30.95, fileRow0.x, fileRow0.y], [31.3, fileRow0.x, fileRow0.y], [32.5, DROP.x, DROP.y], [33.2, DROP.x + 110, DROP.y - 50],
];
const clicks = [10.15, 12.85, 16.45, 17.3, 23.9, 25.0, 31.05];

/** What the mirrored phone shows at time `t`. */
export function phoneScreen(t) {
  const layer = (html, style = "") => `<div style="position:absolute;inset:0;isolation:isolate;${style}">${html}</div>`;
  if (t < 10.3) return ui.homeScreen({ pressed: t > 10.05 ? 4 : -1 });
  if (t < 10.7) {
    const p = ease.out(prog(t, 10.3, 10.7));
    return layer(ui.homeScreen()) + layer(ui.settingsScreen(), `transform:scale(${lerp(0.9, 1, p)});opacity:${p}`);
  }
  const scroll = SETTINGS_SCROLL * ease.inOut(prog(t, 11.0, 12.4));
  const settings = ui.settingsScreen({ scroll, pressed: t > 12.8 && t < 13.3 ? 2 : -1 });
  if (t < 13.1) return settings;
  if (t < 15.6) {
    // Display slides in, then the pointer drags it back from the left edge.
    let dx = SCREEN_W * (1 - ease.out(prog(t, 13.1, 13.45)));
    if (t >= 14.1) dx = clamp(path(t, pointer).x - (SX + 8), 0, SCREEN_W);
    if (t >= 14.75) dx = lerp(222, SCREEN_W, ease.out(prog(t, 14.75, 15.05)));
    return layer(settings, `filter:brightness(${lerp(1, 0.75, 1 - dx / SCREEN_W)})`) + layer(ui.displayScreen(), `transform:translateX(${dx}px);box-shadow:-10px 0 30px rgba(0,0,0,.2)`);
  }
  if (t < 16.0) {
    const p = ease.inOut(prog(t, 15.6, 16.0));
    return layer(ui.homeScreen()) + layer(settings, `transform:scale(${lerp(1, 0.6, p)}) translateY(${lerp(0, -80, p)}px);border-radius:40px;opacity:${1 - p}`);
  }
  if (t < 16.55) return ui.homeScreen({ pressed: t > 16.35 ? 5 : -1 });
  const opened = ease.out(prog(t, 16.55, 16.9));
  return layer(ui.homeScreen()) + layer(ui.notesScreen(noteState(t)), `transform:scale(${lerp(0.85, 1, opened)});opacity:${opened}`);
}

// Scene 4: pinyin typed on the Mac, candidates in the Mac's window, text pasted into the phone.
const PINYIN = "nihaoshijie";
const KEY_START = 17.8;
const KEY_GAP = 0.16;
const COMMIT = 19.95;
const ENGLISH = [["⇧", 20.45], ["H", 20.6], ["e", 20.78], ["l", 20.94], ["l", 21.1], ["o", 21.28], ["!", 21.5]];
function typedPinyin(t) {
  return PINYIN.slice(0, clamp(Math.floor((t - KEY_START) / KEY_GAP) + 1, 0, PINYIN.length));
}
function candidateList(n) {
  if (n <= 1) return ["你", "呢", "那", "能"];
  if (n === 2) return ["你", "尼", "泥", "拟"];
  if (n <= 5) return ["你好", "拟好", "你", "尼"];
  if (n <= 8) return ["你好是", "你好时", "你好", "你"];
  if (n <= 10) return ["你好世", "你好", "你", "尼"];
  return ["你好世界", "你好", "拟好", "你"];
}
function noteState(t) {
  const focused = t >= 17.3;
  let text = t >= COMMIT ? "你好世界" : "";
  const latin = ENGLISH.filter(([k, at]) => k !== "⇧" && t >= at).map(([k]) => k).join("");
  if (latin) text += " " + latin;
  return { text, focused, caret: focused && Math.floor(t * 2.2) % 2 === 0 };
}
function typingOverlay(t) {
  if (t < KEY_START - 0.1 || t > 22.6) return "";
  const fade = 1 - prog(t, 22.2, 22.6);
  const pressed = [...PINYIN].map((k, i) => [k, KEY_START + i * KEY_GAP]).concat(ENGLISH);
  const recent = pressed.filter(([, at]) => at <= t).slice(-4).map(([k, at]) => [k, 1 - prog(t, at, at + 0.14)]);
  let html = `<div style="opacity:${fade}">${ui.keycaps(430, 470, recent)}</div>`;
  if (t >= KEY_START && t < COMMIT + 0.15) {
    const n = typedPinyin(t).length;
    const pop = ease.out(prog(t, KEY_START, KEY_START + 0.2));
    html += `<div style="opacity:${pop * (1 - prog(t, COMMIT, COMMIT + 0.15))}">${ui.candidates(NOTE_BODY.x - 20, NOTE_BODY.y + 18, candidateList(n))}</div>`;
  }
  return html;
}

// Scene 2: the physical phone, plugged in from below.
function physicalPhone(t) {
  if (t > 9.1) return "";
  const out = ease.inOut(prog(t, 8.2, 9.0));
  const x = 1450 + out * 700;
  const plugTop = lerp(1110, 878, ease.out(prog(t, 4.5, 5.15)));
  const on = t >= 5.3;
  const pulse = prog(t, 5.15, 5.85);
  const screen = on ? `<div style="position:absolute;left:0;top:0;width:360px;height:780px;transform:scale(${300 / 360});transform-origin:0 0">${ui.homeScreen()}</div>` : "";
  return `<div style="position:absolute;left:${x - 162}px;top:200px;width:324px;height:674px;border-radius:46px;background:#0d0f13;box-shadow:0 30px 60px rgba(0,0,0,.4),inset 0 0 0 2px #2b3038">
      <div style="position:absolute;left:12px;top:12px;width:300px;height:650px;border-radius:36px;overflow:hidden;background:#05070a">${screen}<div style="position:absolute;inset:0;background:#000;opacity:${1 - ease.out(prog(t, 5.3, 5.7))}"></div></div></div>
    ${pulse > 0 && pulse < 1 ? `<div style="position:absolute;left:${x}px;top:878px;width:120px;height:120px;margin:-60px 0 0 -60px;border-radius:50%;border:5px solid #43d58a;transform:scale(${lerp(0.3, 1.6, ease.out(pulse))});opacity:${1 - pulse}"></div>` : ""}
    <div style="position:absolute;left:${x - 9}px;top:${plugTop + 36}px;width:18px;height:400px;background:linear-gradient(90deg,#c9ced6,#f3f5f8,#c9ced6)"></div>
    <div style="position:absolute;left:${x - 17}px;top:${plugTop}px;width:34px;height:46px;border-radius:9px 9px 6px 6px;background:linear-gradient(90deg,#d6dbe2,#ffffff,#d6dbe2);box-shadow:0 4px 10px rgba(0,0,0,.25)"></div>`;
}

function mirror(t) {
  if (t < 5.6 || t > 25.6) return "";
  const open = ease.spring(prog(t, 5.6, 6.4));
  const chrome = t < 23.4 ? 0 : ease.out(prog(t, 23.4, 23.6));
  return ui.mirrorWindow({
    x: mirrorX(t), y: mirrorTop, scale: lerp(0.6, 1, open),
    opacity: Math.min(ease.out(prog(t, 5.6, 5.9)), 1 - prog(t, 25.1, 25.5)),
    chrome, screen: phoneScreen(t),
  });
}

function popover(t) {
  if (t < 23.95 || t > 25.15) return "";
  const p = ease.out(prog(t, 23.95, 24.2));
  return ui.morePanel(POP_LEFT, POP_TOP, { hot: t > 24.6 ? 4 : -1, opacity: Math.min(p, 1 - prog(t, 25.0, 25.15)), scale: lerp(0.92, 1, p) });
}

export function desktopContent(t) {
  const notesOpen = ease.spring(prog(t, 26.1, 26.7));
  const browserOpen = ease.spring(prog(t, 26.8, 27.4));
  const drag = ease.inOut(prog(t, 27.7, 28.8));
  const notes = t < 26.1 ? "" : `<div style="transform:scale(${lerp(0.7, 1, notesOpen)});opacity:${clamp(notesOpen * 1.5)};transform-origin:30% 100%">${ui.freeformWindow({
    x: 110, y: 70, w: 520, h: 430, title: T("Notes", "便签"), iconApp: { c: "#f2a91f", i: "note" }, focused: t < 26.8,
    body: `<div style="padding:22px 26px;font:400 22px/1.5 var(--android);color:#1b1f24"><div style="font:500 28px/1.2 var(--android)">${T("Weekend plans", "周末计划")}</div><div style="color:#6b7280;font-size:14px;margin:8px 0 18px">${T("Today 10:24", "今天 10:24")}</div>你好世界 Hello!</div>`,
  })}</div>`;
  const page = `<div style="padding:16px"><div style="height:40px;border-radius:20px;background:#eef1f6;display:flex;align-items:center;padding:0 16px;font:400 16px var(--android);color:#5b6472">example.com</div>
    <div style="margin-top:18px;display:grid;grid-template-columns:1fr 1fr;gap:14px">${[0, 1, 2, 3].map((i) => `<div>${ui.photo(i + 2, 280, 120, 10)}<div style="height:12px;width:80%;background:#e3e7ee;border-radius:6px;margin-top:10px"></div><div style="height:12px;width:55%;background:#eef1f6;border-radius:6px;margin-top:8px"></div></div>`).join("")}</div></div>`;
  const browser = t < 26.8 ? "" : `<div style="transform:scale(${lerp(0.7, 1, browserOpen)});opacity:${clamp(browserOpen * 1.5)};transform-origin:70% 100%">${ui.freeformWindow({
    x: 560 + 110 * drag, y: 150 + 60 * drag, w: 640, h: 450, title: T("Browser", "浏览器"), iconApp: { c: "#1f9bd8", i: "globe" }, body: page,
  })}</div>`;
  return ui.androidDesktop(notes + browser, { taskbarHot: t > 26.0 && t < 26.2 ? 5 : t > 26.7 && t < 26.9 ? 6 : -1 });
}

function desktop(t) {
  if (t < 25.1 || t > 30.5) return "";
  const open = ease.spring(prog(t, 25.1, 25.8));
  const close = ease.inOut(prog(t, 30.0, 30.45));
  return ui.desktopWindow({
    ...DESK, content: desktopContent(t),
    scale: lerp(0.12, 1, open) * lerp(1, 0.85, close),
    opacity: Math.min(clamp(open * 3), 1 - close),
    origin: `${desktopTile.x - DESK.x}px ${desktopTile.y - DESK.y}px`,
  });
}

function files(t) {
  if (t < 30.0) return "";
  const p = ease.out(prog(t, 30.0, 30.6));
  const selected = t >= 31.05 ? 0 : -1;
  const dragging = t >= 31.3 && t < 32.55;
  let html = ui.filesWindow({ x: lerp(-1150, FILES.x, p), y: FILES.y, selected, dragging: dragging ? 0 : -1 });
  if (dragging) {
    const c = path(t, pointer);
    html += `<div style="position:absolute;left:${c.x - 70}px;top:${c.y - 50}px;z-index:45;opacity:.92;transform:rotate(-4deg)">${ui.photo(0, 140, 100, 10)}<div style="margin-top:6px;font:600 16px var(--ui);color:#fff;text-align:center;text-shadow:0 1px 3px rgba(0,0,0,.5)">IMG_2041.jpg</div></div>`;
  }
  if (t >= 32.55) {
    const pop = ease.spring(prog(t, 32.55, 33.1));
    html += `<div style="position:absolute;left:${DROP.x - 70}px;top:${DROP.y - 70}px;width:140px;text-align:center;transform:scale(${lerp(0.6, 1, pop)});opacity:${clamp(pop * 2)}">
      <div style="display:inline-block;padding:6px;background:#fff;border-radius:8px;box-shadow:0 10px 24px rgba(0,0,0,.3);position:relative">${ui.photo(0, 110, 80, 4)}
        <span style="position:absolute;right:-12px;top:-12px;width:32px;height:32px;border-radius:50%;background:#43d58a;display:grid;place-items:center">${ui.icon("check", 20, "#062b18", 3)}</span></div>
      <div style="margin-top:10px;font:600 17px var(--ui);color:#fff;background:rgba(0,0,0,.25);border-radius:6px;padding:4px 8px;display:inline-block">IMG_2041.jpg</div></div>`;
  }
  return html;
}

/** macOS hides the pointer while you type, until the mouse moves again. */
const typing = (t) => t >= KEY_START - 0.05 && t < 22.9;

function world(t) {
  const clickRing = Math.max(0, ...clicks.map((c) => (t >= c && t < c + 0.45 ? clickAt(t, c) : 0)));
  const c = path(t, pointer);
  return ui.menuBar() + physicalPhone(t) + mirror(t) + popover(t) + desktop(t) + files(t) + typingOverlay(t) +
    (t >= 9.2 && !typing(t) ? cursor(c.x, c.y, clickRing) : "");
}

const at = (start) => (local) => world(start + local);
export const scenes = [
  { start: 4, end: 9, caption: T("Plug in. The mirror opens by itself.", "插上数据线，镜像自动打开"), draw: at(4) },
  { start: 9, end: 15.5, continuous: true, caption: T("Click, scroll and swipe in real time.", "点击、滚动、滑动，实时跟手"), draw: at(9) },
  { start: 15.5, end: 23, continuous: true, badge: T("New in 1.6.1", "1.6.1 新功能"), caption: T("Type with your Mac keyboard, Chinese included.", "用 Mac 键盘打字，中文也行"), draw: at(15.5) },
  { start: 23, end: 30, continuous: true, caption: T("Desktop mode: Android apps in their own windows.", "桌面模式：安卓应用各开一个窗口"), draw: at(23) },
  { start: 30, end: 35, continuous: true, caption: T("Drag files between phone and Mac.", "手机和 Mac 之间直接拖文件"), draw: at(30) },
];
