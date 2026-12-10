// Xiaohongshu carousel: seven 3:4 images (1080×1440) in Chinese, built from the film's drawings.
import { appIcon, cursor, esc } from "./core.js";
import * as ui from "./ui.js";
import { desktopContent } from "./scenes.js";

const header = () => `<div class="x-head">${appIcon(76)}<b>DroidMirroring</b></div>`;
/** `title` lines may wrap a phrase in [ ] to put the green marker under it. */
const title = (lines, top = 168) =>
  `<h1 class="x-title" style="top:${top}px">${lines.map((l) => esc(l).replace(/\[(.+?)\]/g, '<span class="hl">$1</span>')).join("<br>")}</h1>`;
const points = (list, top) =>
  `<ul class="x-points" style="top:${top}px">${list.map((p) => `<li>${ui.icon("check", 30, "#43d58a", 3)}<span>${esc(p)}</span></li>`).join("")}</ul>`;
const chip = (text, x, y) => `<span class="x-chip" style="left:${x}px;top:${y}px"><i></i>${esc(text)}</span>`;

/** A phone lying beside the Mac, home screen on, cable plugged in from below. */
function handset(x, y) {
  return `<div class="x-handset" style="left:${x}px;top:${y}px"><div class="x-handset-screen"><div style="width:360px;height:780px;transform:scale(${276 / 360});transform-origin:0 0">${ui.homeScreen()}</div></div></div>
    <div class="x-plug" style="left:${x + 150 - 17}px;top:${y + 624}px"></div><div class="x-cable" style="left:${x + 150 - 9}px;top:${y + 660}px"></div>`;
}

const slides = [
  () => `<div class="xhs dark">${header()}
    ${title(["安卓手机", "装进 [Mac 窗口]"], 190)}
    <p class="x-sub" style="top:516px">免费开源 · 插线即用 · 中文也能打</p>
    ${ui.mirrorWindow({ x: 348, y: 612, chrome: 1, screen: ui.homeScreen() })}
    ${chip("USB / Wi-Fi 都能连", 690, 800)}${chip("USB 延迟低于 80 ms", 20, 990)}
    ${chip("免费开源", 720, 1120)}${chip("Apple 芯片 · Intel 通用", 20, 1250)}</div>`,

  () => `<div class="xhs">${header()}
    ${title(["插上线", "镜像[自动打开]"])}
    ${points(["USB 插上就能用，Android 11+ 还能无线连", "镜像时手机不息屏，Mac 上点一下就唤醒"], 430)}
    ${ui.mirrorWindow({ x: 110, y: 640, screen: ui.homeScreen() })}${handset(650, 730)}
    <div class="x-arrow" style="left:530px;top:960px">${ui.icon("chevRight", 64, "#fff", 2.6)}</div></div>`,

  () => `<div class="xhs">${header()}
    <span class="x-badge" style="top:168px">1.6.1 新功能</span>
    ${title(["用 [Mac 输入法]", "打中文"], 236)}
    ${points(["Mac 自带候选框，选词直接上屏", "手机键盘自动收起，不挡画面"], 500)}
    ${ui.mirrorWindow({ x: 110, y: 660, screen: ui.notesScreen({ text: "周末去", focused: true, caret: true }) })}
    ${ui.candidates(330, 1012, ["爬山", "怕山", "爬", "怕"])}
    ${ui.keycaps(560, 1150, [["s", 0], ["h", 0], ["a", 0], ["n", 1]])}</div>`,

  () => `<div class="xhs">${header()}
    ${title(["桌面模式", "手机秒变[电脑]"])}
    ${points(["支持三星 DeX 和 Android 14+ 自由窗口", "每个应用一个窗口，随意拖动"], 430)}
    ${ui.desktopWindow({ x: 41, y: 690, w: 1280, h: 818, scale: 0.78, origin: "0 0", content: desktopContent(28.3) })}</div>`,

  () => `<div class="xhs">${header()}
    ${title(["照片文件", "直接[拖到 Mac]"])}
    ${points(["浏览手机存储，双向拖放", "还能直接安装 APK"], 430)}
    ${ui.filesWindow({ x: -23, y: 650, scale: 0.88, selected: 0, dragging: 0 })}
    <div class="x-drag" style="left:700px;top:1170px">${ui.photo(0, 190, 136, 12)}<span>IMG_2041.jpg</span></div>
    ${cursor(800, 1250)}</div>`,

  () => `<div class="xhs">${header()}
    ${title(["边框颜色", "[随你换]"])}
    ${points(["8 种预设颜色，还能自定义", "画质一键切换：省电 / 均衡 / 最佳"], 430)}
    ${ui.settingsWindow({ x: 25, y: 650, scale: 0.88, bezel: "Blue" })}</div>`,

  () => `<div class="xhs dark x-end">
    <div class="x-end-icon">${appIcon(220)}</div>
    <div class="x-end-name">DroidMirroring</div>
    <div class="x-end-sub">安卓手机，装进 Mac 窗口</div>
    <dl class="x-facts">
      <div><dt>系统</dt><dd>macOS 15 及以上</dd></div>
      <div><dt>芯片</dt><dd>Apple 芯片、Intel 通用</dd></div>
      <div><dt>连接</dt><dd>USB，或 Android 11+ 无线</dd></div>
      <div><dt>价格</dt><dd>免费开源（Apache-2.0）</dd></div>
    </dl>
    <div class="x-get">GitHub 搜索 droidMirroring-mac</div>
    <div class="x-note">图中界面为示意，手机内容为虚构</div></div>`,
];

const root = document.getElementById("xhs");
window.STILLS = {
  names: slides.map((_, i) => `xhs-${i + 1}`),
  ready: document.fonts.ready,
  async show(name) {
    root.innerHTML = slides[Number(name.split("-")[1]) - 1]();
    await Promise.all([...root.querySelectorAll("img")].map((img) => img.decode().catch(() => {})));
  },
};
if (!new URLSearchParams(location.search).has("render")) window.STILLS.show(location.hash.slice(1) || "xhs-1");
