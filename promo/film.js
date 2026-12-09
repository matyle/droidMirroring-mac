import { T, lang, prog, ease, caption, card } from "./core.js";
import { scenes as appScenes } from "./scenes.js";

const DURATION = 40;
const stage = document.getElementById("stage");

/** [start, end) in seconds; `draw` gets time since the scene's start. */
const timeline = [
  { start: 0, end: 4, draw: (t) => card({ t, sub: T("Your Android phone, in a Mac window.", "你的安卓手机，就在 Mac 窗口里") }) },
  ...appScenes,
  {
    start: 35, end: 40,
    draw: (t) => card({
      t,
      sub: T("Free and open source · macOS 15+ · Apple silicon & Intel", "免费开源 · macOS 15+ · 支持 Apple 芯片与 Intel"),
      url: "github.com/matyle/droidMirroring-mac",
    }),
  },
];

/** Fade between neighbouring scenes over this many seconds, centred on the cut. */
const FADE = 0.5;

function frame(time) {
  const t = Math.min(Math.max(time, 0), DURATION - 1e-6);
  const i = timeline.findIndex((s) => t >= s.start && t < s.end);
  const scene = timeline[i];
  let html = `<div class="layer">${scene.draw(t - scene.start)}</div>`;
  const prev = timeline[i - 1];
  if (prev && !scene.continuous && t < scene.start + FADE / 2) {
    const p = ease.inOut(prog(t, scene.start - FADE / 2, scene.start + FADE / 2));
    html = `<div class="layer">${prev.draw(t - prev.start)}</div><div class="layer" style="opacity:${p}">${scene.draw(t - scene.start)}</div>`;
  }
  const next = timeline[i + 1];
  if (next && !next.continuous && t > scene.end - FADE / 2) {
    const p = ease.inOut(prog(t, next.start - FADE / 2, next.start + FADE / 2));
    html += `<div class="layer" style="opacity:${p}">${next.draw(t - next.start)}</div>`;
  }
  if (scene.caption) {
    const local = t - scene.start;
    const fadeOut = 1 - prog(t, scene.end - 0.35, scene.end);
    html += caption(scene.caption, Math.min(prog(local, 0.35, 0.85), fadeOut), scene.badge);
  }
  stage.innerHTML = html;
}

window.FILM = { duration: DURATION, lang, seek: frame, ready: document.fonts.ready };

// Preview: play in real time with a scrubber unless the renderer drives it (?render).
if (!new URLSearchParams(location.search).has("render")) {
  const controls = document.getElementById("controls");
  const play = document.getElementById("play");
  const scrub = document.getElementById("scrub");
  const clock = document.getElementById("clock");
  const langLink = document.getElementById("lang");
  controls.hidden = false;
  langLink.href = lang === "zh" ? "?lang=en" : "?lang=zh";
  langLink.textContent = lang === "zh" ? "English" : "中文";
  const fit = () => {
    const k = Math.min(innerWidth / 1920, (innerHeight - 44) / 1080);
    stage.style.transform = `scale(${k})`;
  };
  addEventListener("resize", fit);
  fit();
  let playing = true;
  let t0 = performance.now();
  let at = Number(location.hash.slice(1)) || 0;
  play.onclick = () => {
    playing = !playing;
    play.textContent = playing ? "Pause" : "Play";
    t0 = performance.now() - at * 1000;
  };
  scrub.oninput = () => {
    at = Number(scrub.value);
    t0 = performance.now() - at * 1000;
    frame(at);
  };
  document.fonts.ready.then(() => {
    t0 = performance.now() - at * 1000;
    const tick = (now) => {
      if (playing) {
        at = ((now - t0) / 1000) % DURATION;
        frame(at);
        scrub.value = at;
        clock.textContent = at.toFixed(2);
      }
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  });
}
