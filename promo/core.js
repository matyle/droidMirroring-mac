// Drawing helpers shared by the film and the README stills. Every function returns an
// HTML string and depends only on its arguments, so a frame is a pure function of time.

const params = new URLSearchParams(location.search);
export const lang = params.get("lang") === "zh" ? "zh" : "en";
export const T = (en, zh) => (lang === "zh" ? zh : en);

export const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
/** 0 before `a`, 1 after `b`, linear in between (seconds). */
export const prog = (t, a, b) => clamp((t - a) / (b - a));
export const lerp = (a, b, p) => a + (b - a) * p;
export const ease = {
  out: (p) => 1 - (1 - p) ** 3,
  inOut: (p) => (p < 0.5 ? 4 * p ** 3 : 1 - (-2 * p + 2) ** 3 / 2),
  /** Overshoots once and settles, like a window springing open. */
  spring: (p) => (p >= 1 ? 1 : 1 - Math.cos(p * Math.PI * 2.5) * Math.exp(-p * 6)),
};

/** Position along `[[t, x, y], …]`, eased between keyframes and held before the first and after the last. */
export function path(t, keys) {
  if (t <= keys[0][0]) return { x: keys[0][1], y: keys[0][2] };
  for (let i = 1; i < keys.length; i++) {
    const [t1, x1, y1] = keys[i];
    if (t <= t1) {
      const [t0, x0, y0] = keys[i - 1];
      const p = ease.inOut(prog(t, t0, t1));
      return { x: lerp(x0, x1, p), y: lerp(y0, y1, p) };
    }
  }
  const last = keys[keys.length - 1];
  return { x: last[1], y: last[2] };
}

export const esc = (s) =>
  String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** The macOS arrow pointer, tip at (x, y); `click` 0…1 draws the press ring. */
export function cursor(x, y, click = 0) {
  const ring = click > 0 && click < 1
    ? `<div class="click" style="left:${x}px;top:${y}px;transform:translate(-50%,-50%) scale(${lerp(0.3, 1.4, ease.out(click))});opacity:${1 - click}"></div>`
    : "";
  return `${ring}<svg class="cursor" style="left:${x}px;top:${y}px" width="34" height="46" viewBox="0 0 17 23"><path d="M1 1v17.5l4.3-4.1 2.8 6.6 3-1.3-2.8-6.4H14z" fill="#000" stroke="#fff" stroke-width="1.3" stroke-linejoin="round"/></svg>`;
}

/** Click ring progress for a click at `at` seconds. */
export const clickAt = (t, at) => prog(t, at, at + 0.45);

export function caption(text, p, badge) {
  if (p <= 0) return "";
  const y = lerp(24, 0, ease.out(clamp(p * 2)));
  const chip = badge ? `<span class="badge">${esc(badge)}</span>` : "";
  return `<div class="caption" style="opacity:${clamp(p * 2)};transform:translate(-50%,${y}px)">${chip}${esc(text)}</div>`;
}

/** The app's icon. Its PNG is opaque with white corners, so it is clipped to the icon's own
 *  rounded square (corner radius ≈ 23% of the width, measured from icon_512.png). */
export const appIcon = (size) =>
  `<div style="width:${size}px;height:${size}px;border-radius:23%;overflow:hidden;flex:none"><img src="assets/app-icon.png" width="${size}" height="${size}" alt="" style="display:block"></div>`;

/** Title and end cards: navy with the website's dot grid. */
export function card({ t, title, sub, url }) {
  const a = (start) => ease.out(prog(t, start, start + 0.7));
  const rise = (start) => `opacity:${a(start)};transform:translateY(${lerp(18, 0, a(start))}px)`;
  return `<div class="card">
    <div style="transform:scale(${lerp(0.7, 1, ease.spring(prog(t, 0.1, 1.1)))});opacity:${a(0.1)}">${appIcon(220)}</div>
    <div class="card-name" style="${rise(0.45)}">DroidMirroring</div>
    <div class="card-sub" style="${rise(0.85)}">${esc(sub)}</div>
    ${url ? `<div class="card-url" style="${rise(1.25)}">${esc(url)}</div>` : ""}
    ${title ? `<div class="card-badge" style="${rise(1.25)}">${esc(title)}</div>` : ""}
  </div>`;
}
