// DroidMirroring's windows redrawn from the app's SwiftUI layout (sizes in px at 1.5 × the
// app's points), plus a generic Android phone. Every name, photo and app on the phone is made up.
import { T, esc, clamp, lerp } from "./core.js";

// ---------- icons: 24×24 stroke glyphs standing in for the app's SF Symbols ----------
const G = {
  ellipsis: '<circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/>',
  back: '<path d="M15 5l-7 7 7 7"/>',
  home: '<circle cx="12" cy="12" r="7"/>',
  recents: '<rect x="6" y="8" width="12" height="11" rx="2"/><path d="M8 5h8"/>',
  folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  display: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M9 20h6M12 16v4"/>',
  camera: '<path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/>',
  record: '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="3.5" fill="currentColor"/>',
  rotate: '<path d="M20 11a8 8 0 1 0-2.3 5.7"/><path d="M20 4v7h-7"/>',
  clipboard: '<rect x="6" y="5" width="12" height="15" rx="2" fill="currentColor" fill-opacity=".25"/><path d="M9 5V3h6v2"/>',
  moon: '<path d="M20 14A8 8 0 1 1 10 4a6.5 6.5 0 0 0 10 10z" fill="currentColor"/>',
  speaker: '<path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor"/><path d="M16 9a4 4 0 0 1 0 6M18.5 6.5a7.5 7.5 0 0 1 0 11"/>',
  pin: '<path d="M9 3h6l-1 6 3 3H7l3-3zM12 12v9"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M5 5l1.4 1.4M17.6 17.6 19 19M5 19l1.4-1.4M17.6 6.4 19 5"/>',
  power: '<path d="M12 3v8"/><path d="M6.3 7a8 8 0 1 0 11.4 0"/>',
  gear: '<circle cx="12" cy="12" r="3"/><path d="M12 2l1.6 2.6 3-.8.8 3 2.6 1.6-1.4 2.6 1.4 2.6-2.6 1.6-.8 3-3-.8L12 22l-1.6-2.6-3 .8-.8-3L4 15.6 5.4 13 4 10.4l2.6-1.6.8-3 3 .8z"/>',
  phone: '<rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
  drive: '<rect x="3" y="13" width="18" height="7" rx="2"/><path d="M5 13l2-8h10l2 8M17 16.5h.01"/>',
  photo: '<rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="9" cy="10" r="1.8"/><path d="M21 16l-5-5-8 8"/>',
  down: '<circle cx="12" cy="12" r="9"/><path d="M12 7v9M8 12l4 4 4-4"/>',
  up: '<circle cx="12" cy="12" r="9"/><path d="M12 17V8M8 12l4-4 4 4"/>',
  film: '<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 3v18M16 3v18M4 8h4M4 16h4M16 8h4M16 16h4"/>',
  music: '<path d="M9 18V5l11-2v13"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="16" r="2.5"/>',
  doc: '<path d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4"/>',
  chevUp: '<path d="M6 15l6-6 6 6"/>',
  chevRight: '<path d="M9 6l6 6-6 6"/>',
  reload: '<path d="M20 12a8 8 0 1 1-2.3-5.7L20 8.5"/><path d="M20 3v5.5h-5.5"/>',
  folderPlus: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M12 10v6M9 13h6"/>',
  macwindow: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 8h18"/>',
  wifi: '<path d="M2 9a15 15 0 0 1 20 0M5.5 12.5a10 10 0 0 1 13 0M9 16a5 5 0 0 1 6 0"/><circle cx="12" cy="19" r="1" fill="currentColor"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/>',
  bell: '<path d="M6 16V11a6 6 0 0 1 12 0v5l2 2H4zM10 21h4"/>',
  battery: '<rect x="3" y="7" width="16" height="10" rx="2"/><path d="M21 10v4"/>',
  bolt: '<path d="M13 2L4 14h7l-1 8 9-12h-7z" fill="currentColor"/>',
  palette: '<path d="M12 3a9 9 0 1 0 0 18c1.5 0 2-1 2-2s-1-1.5-1-2.5S14 15 15 15h2a4 4 0 0 0 4-4c0-4.4-4-8-9-8z" fill="currentColor" fill-opacity=".25"/><circle cx="8" cy="10" r="1.2" fill="currentColor"/><circle cx="12" cy="7" r="1.2" fill="currentColor"/><circle cx="16" cy="10" r="1.2" fill="currentColor"/>',
  sliders: '<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>',
  wrench: '<path d="M14.5 6.5a4 4 0 0 0 5 5L12 19a2 2 0 0 1-3-3l7.5-7.5"/><path d="M3 21l4-4"/>',
  menubar: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 9h18"/>',
  leaf: '<path d="M5 19c0-8 5-14 15-14 0 10-6 15-14 15" fill="currentColor" fill-opacity=".25"/><path d="M5 19L14 10"/>',
  gauge: '<path d="M4 16a8 8 0 1 1 16 0"/><path d="M12 16l4-5"/>',
  sparkles: '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z" fill="currentColor"/>',
  trash: '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>',
  terminal: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M7 9l3 3-3 3M12 15h5"/>',
  message: '<path d="M4 5h16v11H9l-5 4z"/>',
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>',
  note: '<rect x="5" y="3" width="14" height="18" rx="2"/><path d="M8 8h8M8 12h8M8 16h5"/>',
  calendar: '<rect x="4" y="5" width="16" height="15" rx="2"/><path d="M4 10h16M9 3v4M15 3v4"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  call: '<path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2z"/>',
  mouse: '<rect x="7" y="3" width="10" height="18" rx="5"/><path d="M12 7v4"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  minus: '<path d="M5 12h14"/>',
  square: '<rect x="5" y="5" width="14" height="14" rx="1.5"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>',
  check: '<path d="M5 12l5 5 9-10"/>',
  brightness: '<circle cx="12" cy="12" r="4" fill="currentColor"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M5 5l1.4 1.4M17.6 17.6 19 19M5 19l1.4-1.4M17.6 6.4 19 5"/>',
  apps: '<rect x="4" y="4" width="6" height="6" rx="1.5"/><rect x="14" y="4" width="6" height="6" rx="1.5"/><rect x="4" y="14" width="6" height="6" rx="1.5"/><rect x="14" y="14" width="6" height="6" rx="1.5"/>',
  shield: '<path d="M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/>',
  access: '<circle cx="12" cy="5" r="2"/><path d="M5 9l7 1 7-1M12 10v5l-3 6M12 15l3 6"/>',
  devices: '<rect x="3" y="5" width="12" height="10" rx="1.5"/><rect x="15" y="8" width="6" height="11" rx="1.5"/><path d="M6 19h6"/>',
};
export function icon(name, size = 24, color = "currentColor", width = 1.8) {
  return `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="${color}" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round" style="color:${color};flex:none">${G[name] ?? ""}</svg>`;
}

const box = (x, y, w, h, style = "", inner = "") =>
  `<div style="position:absolute;left:${x}px;top:${y}px;width:${w}px;height:${h}px;${style}">${inner}</div>`;

// ---------- macOS pieces ----------
export function menuBar() {
  const menus = T(["File", "Edit", "View", "Window", "Help"], ["文件", "编辑", "显示", "窗口", "帮助"]);
  return `<div class="mac-menubar"><b>DroidMirroring</b>${menus.map((m) => `<span>${m}</span>`).join("")}<span class="mb-right">${icon("wifi", 22, "#fff")}${icon("battery", 24, "#fff")}<span>${T("Wed Dec 9  10:24", "12月9日 周三  10:24")}</span></span></div>`;
}
export const trafficLights = (opacity = 1, hideAll = false) =>
  hideAll ? "" : `<div class="lights" style="opacity:${opacity}"><i></i><i></i><i></i></div>`;

/** Mac pinyin candidate window. */
export function candidates(x, y, list, selected = 0) {
  return `<div class="cands" style="left:${x}px;top:${y}px">${list.map((c, i) => `<span class="${i === selected ? "on" : ""}"><small>${i + 1}</small>${esc(c)}</span>`).join("")}</div>`;
}

/** A row of keycaps; `keys` are [label, pressedAmount 0…1]. */
export function keycaps(x, y, keys) {
  return `<div class="keys" style="left:${x}px;top:${y}px">${keys.map(([k, p]) => `<span style="transform:translateY(${p * 4}px);background:${p > 0.05 ? "#dfe7ff" : "#fff"}">${esc(k)}</span>`).join("")}</div>`;
}

// ---------- the phone (Android, generic) ----------
export const SCREEN_W = 360;
export const SCREEN_H = 780;

const apps = () => [
  { n: T("Phone", "电话"), c: "#34a853", i: "call" },
  { n: T("Messages", "信息"), c: "#3d7bf7", i: "message" },
  { n: T("Camera", "相机"), c: "#5f6672", i: "camera" },
  { n: T("Gallery", "相册"), c: "#e8578a", i: "photo" },
  { n: T("Settings", "设置"), c: "#6b7280", i: "gear" },
  { n: T("Notes", "便签"), c: "#f2a91f", i: "note" },
  { n: T("Browser", "浏览器"), c: "#1f9bd8", i: "globe" },
  { n: T("Files", "文件"), c: "#3b82f6", i: "folder" },
  { n: T("Calendar", "日历"), c: "#7c5cf0", i: "calendar" },
  { n: T("Clock", "时钟"), c: "#25303f", i: "clock" },
  { n: T("Music", "音乐"), c: "#ef5a3c", i: "music" },
  { n: T("Weather", "天气"), c: "#1fa2b8", i: "sun" },
];
export const appTile = (a, size = 56) =>
  `<div class="a-tile" style="width:${size}px;height:${size}px;border-radius:${size * 0.3}px;background:${a.c}">${icon(a.i, size * 0.52, "#fff", 2)}</div>`;

export function statusBar(dark = false) {
  const c = dark ? "#1b1f24" : "#fff";
  return `<div class="a-status" style="color:${c}"><span>10:24</span><span class="a-status-r">${icon("wifi", 16, c, 2.2)}${icon("battery", 18, c, 2)}</span></div>`;
}

/** Home screen; the tile at `pressed` dims while tapped. */
export function homeScreen({ pressed = -1 } = {}) {
  const list = apps().slice(0, 8);
  const dock = [apps()[0], apps()[1], apps()[6], apps()[2]];
  return `<div class="a-screen a-home">${statusBar()}
    <div class="a-clock">10:24</div>
    <div class="a-date">${T("Wednesday, December 9", "12月9日 星期三")}</div>
    <div class="a-grid">${list.map((a, i) => `<div class="a-app" style="opacity:${i === pressed ? 0.55 : 1}">${appTile(a)}<span>${a.n}</span></div>`).join("")}</div>
    <div class="a-dock">${dock.map((a) => appTile(a, 52)).join("")}</div>
    <div class="a-gesture"></div></div>`;
}

const settingsRows = () => [
  [T("Connections", "连接"), T("Wi-Fi · Bluetooth · Data usage", "WLAN · 蓝牙 · 流量使用"), "wifi", "#3d7bf7"],
  [T("Connected devices", "已连接的设备"), T("Quick Share · Android Auto", "快速分享 · 投屏"), "devices", "#1fa2b8"],
  [T("Display", "显示"), T("Brightness · Dark mode", "亮度 · 深色模式"), "brightness", "#34a853"],
  [T("Sound and vibration", "声音和振动"), T("Ringtone · Volume", "铃声 · 音量"), "speaker", "#7c5cf0"],
  [T("Notifications", "通知"), T("App notifications", "应用程序通知"), "bell", "#ef5a3c"],
  [T("Wallpaper and style", "壁纸和样式"), T("Wallpapers · Color palette", "壁纸 · 调色板"), "palette", "#e8578a"],
  [T("Battery", "电池"), T("Power saving · Charging", "省电 · 充电"), "battery", "#2fae5a"],
  [T("Apps", "应用程序"), T("Default apps · Permissions", "默认应用程序 · 权限"), "apps", "#3b82f6"],
  [T("Security and privacy", "安全和隐私"), T("Screen lock · Permissions", "锁屏 · 权限"), "shield", "#5b6472"],
  [T("Accessibility", "无障碍"), T("Vision · Hearing", "视觉 · 听觉"), "access", "#1f9bd8"],
  [T("About phone", "关于手机"), T("Status · Software", "状态 · 软件"), "info", "#8e8c99"],
];
export function settingsScreen({ scroll = 0, pressed = -1 } = {}) {
  return `<div class="a-screen a-light">${statusBar(true)}
    <div class="a-scroll" style="transform:translateY(${-scroll}px)">
      <div class="a-bigtitle">${T("Settings", "设置")}</div>
      <div class="a-search">${icon("search", 18, "#6b7280", 2)}<span>${T("Search settings", "搜索设置")}</span></div>
      <div class="a-card">${settingsRows().map(([t, s, i, c], n) => `<div class="a-row" style="background:${n === pressed ? "#e9edf3" : "transparent"}"><span class="a-ri" style="background:${c}">${icon(i, 18, "#fff", 2)}</span><span><b>${t}</b><small>${s}</small></span></div>`).join("")}</div>
    </div><div class="a-gesture dark"></div></div>`;
}
export function displayScreen() {
  const toggle = (on) => `<span class="a-toggle ${on ? "on" : ""}"><i></i></span>`;
  return `<div class="a-screen a-light">${statusBar(true)}
    <div class="a-appbar">${icon("back", 22, "#1b1f24", 2.2)}<b>${T("Display", "显示")}</b></div>
    <div class="a-card"><div class="a-modes"><span class="on"><i style="background:#f4f6fa"></i>${T("Light", "浅色")}</span><span><i style="background:#1b1f24"></i>${T("Dark", "深色")}</span></div></div>
    <div class="a-card a-pad"><b>${T("Brightness", "亮度")}</b><div class="a-slider"><i style="width:62%"></i></div>
      <div class="a-line"><span>${T("Adaptive brightness", "自适应亮度")}</span>${toggle(true)}</div></div>
    <div class="a-card a-pad"><div class="a-line"><span>${T("Eye comfort shield", "护眼模式")}</span>${toggle(false)}</div>
      <div class="a-line"><span>${T("Screen timeout", "屏幕超时")}<small>${T("30 seconds", "30 秒")}</small></span></div>
      <div class="a-line"><span>${T("Font size and style", "字体大小和样式")}</span></div></div>
    <div class="a-gesture dark"></div></div>`;
}
/** Notes app; `text` is the note body so far, `caret` shows the insertion bar. */
export function notesScreen({ text = "", caret = false, focused = false } = {}) {
  return `<div class="a-screen a-light">${statusBar(true)}
    <div class="a-appbar">${icon("back", 22, "#1b1f24", 2.2)}<b>${T("Notes", "便签")}</b></div>
    <div class="a-note">
      <div class="a-note-title">${T("Weekend plans", "周末计划")}</div>
      <div class="a-note-meta">${T("Today 10:24", "今天 10:24")}</div>
      <div class="a-note-body ${focused ? "focus" : ""}">${esc(text)}${caret ? '<i class="a-caret"></i>' : ""}${!text && !caret ? `<span class="a-ph">${T("Start typing", "开始输入")}</span>` : ""}</div>
    </div><div class="a-gesture dark"></div></div>`;
}

// ---------- DroidMirroring windows ----------
/** Mirror window: 32pt chrome strip, 8pt bezel, radii 34/26 (×1.5 here). `chrome` fades the
 *  traffic lights and the ⋯ pill, which the app shows only while the pointer is near the top. */
export function mirrorWindow({ x, y, scale = 1, screen, chrome = 0, bezel = "#000", noPill = false, opacity = 1 }) {
  const w = SCREEN_W + 24;
  const h = SCREEN_H + 48 + 24;
  return `<div class="mirror" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px;transform:scale(${scale});opacity:${opacity}">
    ${trafficLights(chrome)}
    ${noPill ? "" : `<div class="pill" style="opacity:${chrome}">${icon("ellipsis", 24, "#fff")}</div>`}
    <div class="bezel" style="background:${bezel}"><div class="screen">${screen}</div></div></div>`;
}
export const MIRROR_W = SCREEN_W + 24;
export const MIRROR_H = SCREEN_H + 72;

/** The waiting state shown in the same frame before a phone connects. */
export function waitingScreen({ locked = false } = {}) {
  const c = locked ? "#f08a24" : "#3b82f6";
  return `<div class="a-screen waiting">
    <div class="w-icon" style="color:${c};filter:drop-shadow(0 0 18px ${c}88)">${icon(locked ? "lock" : "phone", 84, c, 1.2)}</div>
    <b>${locked ? T("Unlock Your Phone", "请解锁手机") : T("No Device Connected", "未连接设备")}</b>
    <p>${locked ? T("It blocks USB while locked.<br>Mirroring resumes once it's unlocked.", "手机锁定时会阻止 USB 连接。<br>解锁后会自动恢复投屏。") : T("Plug in via USB, or pair a wireless<br>device to start mirroring.", "通过 USB 连接，或无线配对<br>设备以开始投屏。")}</p>
    ${locked ? "" : `<span class="w-btn">${T("Add Wireless Device…", "添加无线设备…")}</span>`}</div>`;
}

/** The ⋯ popover: 340pt wide, 4 columns of 44pt tiles. `hot` highlights one tile. */
export function morePanel(x, y, { hot = -1, opacity = 1, scale = 1 } = {}) {
  const tiles = [
    ["back", T("Back", "返回")], ["home", T("Home", "主页")], ["recents", T("Recents", "最近任务")], ["folder", T("Files", "文件")],
    ["display", T("Desktop", "桌面")], ["camera", T("Capture", "截屏")], ["record", T("Record", "录屏")], ["rotate", T("Rotate", "旋转")],
    ["clipboard", T("Clipboard", "剪贴板"), "#5b4cf0"], ["moon", T("Wake", "亮屏"), "#f2c200"], ["speaker", "Mac"], ["pin", T("Pin", "置顶")],
    ["sun", "Auto Off"], ["30"], ["60", null, "#5b4cf0"], ["90"],
    ["120"], ["power", T("Power", "电源")], ["gear", T("Settings", "设置")],
  ];
  const cell = ([g, label, tint], i) => {
    const fps = /^\d+$/.test(g);
    const color = tint ?? "#1d1d1f";
    const glyph = fps ? `<span class="fps" style="color:${color}">${g}</span>` : icon(g, 27, color, 2);
    return `<div class="tile ${i === hot ? "hot" : ""}"><span class="sq">${glyph}</span><small>${fps ? "FPS" : esc(label)}</small></div>`;
  };
  return `<div class="popover" style="left:${x}px;top:${y}px;opacity:${opacity};transform:scale(${scale})"><span class="arrow"></span>${tiles.map(cell).join("")}</div>`;
}

/** Desktop mode window: unified toolbar, the Android desktop, a status footer. */
export function desktopWindow({ x, y, w, h, content, opacity = 1, scale = 1, origin = "50% 50%", title }) {
  const tb = ["camera", "record", "pin", "ellipsis"].map((g) => `<span class="tb-btn">${icon(g, 22, "#3a3a3c")}</span>`).join("");
  return `<div class="mac-win" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px;opacity:${opacity};transform:scale(${scale});transform-origin:${origin}">
    <div class="titlebar">${trafficLights(1)}<span class="t">${esc(title ?? "Desktop — Android")}</span><span class="tb">${tb}</span></div>
    <div class="dt-content">${content}</div>
    <div class="dt-foot">${icon("display", 18, "#3b82f6")}<b>Android</b><span>·</span><span class="mono">2560×1440</span><span>·</span><span>display #12</span></div></div>`;
}

/** An Android app window inside desktop mode. */
export function freeformWindow({ x, y, w, h, title, iconApp, body, focused = true }) {
  return `<div class="ff-win ${focused ? "focus" : ""}" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px">
    <div class="ff-bar">${appTile(iconApp, 26)}<b>${esc(title)}</b><span>${icon("minus", 18, "#5b6472", 2)}${icon("square", 16, "#5b6472", 2)}${icon("x", 18, "#5b6472", 2)}</span></div>
    <div class="ff-body">${body}</div></div>`;
}
export function androidDesktop(windows = "", { taskbarHot = -1 } = {}) {
  const bar = apps().slice(0, 9).map((a, i) => `<span style="opacity:${i === taskbarHot ? 0.6 : 1}">${appTile(a, 40)}</span>`).join("");
  return `<div class="a-desk">${windows}<div class="a-taskbar"><span class="a-launcher">${icon("apps", 24, "#fff", 2)}</span>${bar}<span class="a-tray">${icon("wifi", 20, "#fff", 2)}${icon("battery", 22, "#fff", 2)}<b>10:24</b></span></div></div>`;
}

/** Made-up photo: sky, sun and hills in one of a few palettes. */
export function photo(seed, w, h, radius = 6) {
  const p = [
    ["#ffb36b", "#ff7b54", "#5b3a8a", "#2d1f5e"],
    ["#8fd3ff", "#4aa3df", "#2f7d5b", "#1f5a43"],
    ["#ffd6e0", "#f49ac1", "#6b5fb5", "#3c3478"],
    ["#c6f1ff", "#7cc4e8", "#e2b26a", "#b07b3a"],
    ["#f7e3a1", "#f0a65b", "#4b6e8f", "#2c4660"],
    ["#d7f5e3", "#8fd1b0", "#5a8f6e", "#355e48"],
  ][seed % 6];
  return `<svg width="${w}" height="${h}" viewBox="0 0 100 70" preserveAspectRatio="xMidYMid slice" style="display:block;border-radius:${radius}px">
    <defs><linearGradient id="sky${seed}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${p[0]}"/><stop offset="1" stop-color="${p[1]}"/></linearGradient></defs>
    <rect width="100" height="70" fill="url(#sky${seed})"/><circle cx="${30 + (seed * 17) % 45}" cy="26" r="9" fill="#fff" fill-opacity=".75"/>
    <path d="M0 52 Q25 ${34 + seed % 3 * 4} 50 48 T100 44 V70 H0z" fill="${p[2]}"/><path d="M0 60 Q35 50 60 60 T100 58 V70 H0z" fill="${p[3]}"/></svg>`;
}

/** The file manager: sidebar, path bar, table, status bar (960×640pt, drawn at 1.1×). */
export function filesWindow({ x, y, opacity = 1, scale = 1, selected = -1, dragging = -1 }) {
  const fav = [
    ["drive", "Internal Storage"], ["photo", "Pictures"], ["camera", "DCIM"],
    ["down", "Downloads"], ["film", "Movies"], ["music", "Music"], ["doc", "Documents"],
  ];
  const files = [
    ["IMG_2041.jpg", "3.2 MB", T("Yesterday", "昨天")], ["IMG_2040.jpg", "2.8 MB", T("Yesterday", "昨天")],
    ["IMG_2036.jpg", "4.1 MB", T("Monday", "星期一")], ["IMG_2031.jpg", "3.6 MB", T("Monday", "星期一")],
    ["IMG_2024.jpg", "2.9 MB", T("Dec 5", "12月5日")], ["VID_2019.mp4", "48.3 MB", T("Dec 3", "12月3日")],
  ];
  const tb = (g, dim) => `<span class="tb-btn" style="opacity:${dim ? 0.4 : 1}">${icon(g, 22, "#3a3a3c")}</span>`;
  return `<div class="mac-win files" style="left:${x}px;top:${y}px;opacity:${opacity};transform:scale(${scale})">
    <div class="fw-side">${trafficLights(1)}
      <small>${T("Device", "设备")}</small>
      <div class="fw-dev">${icon("phone", 26, "#3b82f6")}<span><b>Android</b><i>USB</i></span></div>
      <small>${T("Favorites", "收藏")}</small>
      ${fav.map(([g, n]) => `<div class="fw-fav ${n === "DCIM" ? "on" : ""}">${icon(g, 19, n === "DCIM" ? "#fff" : "#3b82f6")}<span>${n}</span></div>`).join("")}
    </div>
    <div class="fw-main">
      <div class="fw-tool"><span class="t">${esc(T("Files — Android", "文件 — Android"))}</span>${tb("chevUp")}<span style="flex:1"></span>${tb("reload")}${tb("folderPlus")}${tb("up")}${tb("down", selected < 0)}</div>
      <div class="fw-path">${icon("macwindow", 18, "#8e8e93")}${["sdcard", "DCIM", "Camera"].map((p, i, a) => `${icon("chevRight", 12, "#b0b0b5", 2.4)}<span class="${i === a.length - 1 ? "last" : ""}">${p}</span>`).join("")}</div>
      <div class="fw-head"><span>${T("Name", "名称")}</span><span>${T("Size", "大小")}</span><span>${T("Modified", "修改时间")}</span></div>
      ${files.map(([n, s, d], i) => `<div class="fw-row ${i === selected ? "sel" : ""}" style="opacity:${i === dragging ? 0.45 : 1}"><span class="fw-name">${photo(i, 38, 38, 5)}<span><b>${n}</b><small>${s}</small></span></span><span>${s}</span><span>${d}</span></div>`).join("")}
      <div class="fw-status"><span>${T("24 items", "24 个项目")}${selected >= 0 ? T(" · 1 selected", "") : ""}</span><span class="cap">/sdcard/DCIM/Camera</span></div>
    </div></div>`;
}

// ---------- Settings (780pt wide, drawn at 1.5×), Appearance page ----------
export const BEZELS = [
  ["Black", "黑色", "#000000"], ["Graphite", "石墨色", "#3A3A3C"], ["Silver", "银色", "#D1D1D6"], ["White", "白色", "#F5F5F7"],
  ["Gold", "金色", "#E3C9A8"], ["Blue", "蓝色", "#3E5F86"], ["Green", "绿色", "#566F5C"], ["Pink", "粉色", "#E9B8C4"],
];
export function settingsWindow({ x, y, scale = 1, bezel = "Black" }) {
  const nav = [
    [T("General", "通用"), "sliders", "#8E8C99"], [T("Mirror", "投屏"), "display", "#5B4CF0"], [T("Phone", "手机"), "phone", "#2FAE5A"],
    [T("Appearance", "外观"), "palette", "#D9468F", true], [T("Advanced", "高级"), "wrench", "#6B6878"],
  ];
  const hex = BEZELS.find((b) => b[0] === bezel)[2];
  const squares = ["#8C7CFF", "#FF8A65", "#4FC3F7", "#81C784", "#FFD54F", "#F06292", "#9575CD", "#4DB6AC", "#E57373", "#64B5F6", "#AED581", "#BA68C8"];
  const swatch = ([en, zh, c]) => `<div class="sw ${en === bezel ? "on" : ""}"><i style="background:${c}"></i><span>${T(en, zh)}</span></div>`;
  return `<div class="mac-win settings" style="left:${x}px;top:${y}px;transform:scale(${scale});transform-origin:0 0">
    <div class="st-side">${trafficLights(1)}
      <div class="st-app">${`<img src="assets/app-icon.png" width="66" height="66" alt="">`}<span><b>DroidMirroring</b><small>${T("Version 1.6.1", "版本 1.6.1")}</small></span></div>
      <div class="st-phone"><i></i><span><b>Android</b><small>${T("Connected over USB", "已通过 USB 连接")}</small></span></div>
      ${nav.map(([n, g, c, on]) => `<div class="st-nav ${on ? "on" : ""}"><span class="st-tile" style="background:${c}">${icon(g, 22, "#fff", 2)}</span>${n}</div>`).join("")}
    </div>
    <div class="st-main">
      <h2>${T("Appearance", "外观")}</h2>
      <div class="st-desk"><div class="st-phone-prev" style="background:${hex}"><div class="st-prev-screen">
        <div class="st-grid">${squares.map((c) => `<i style="background:${c}"></i>`).join("")}</div>
        <div class="st-dock">${["#4FC3F7", "#81C784", "#FF8A65", "#8C7CFF"].map((c) => `<i style="background:${c}"></i>`).join("")}</div></div></div></div>
      <div class="st-label">${T("Bezel color", "边框颜色")}</div>
      <div class="st-card st-swatches">${BEZELS.map(swatch).join("")}<div class="sw"><i style="background:conic-gradient(#f44,#fd4,#4d6,#4cf,#64f,#f4c,#f44)"></i><span>${T("Custom", "自定义")}</span></div></div>
    </div></div>`;
}
