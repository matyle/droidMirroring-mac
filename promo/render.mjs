// Renders the promo film to MP4 (and a GIF loop), and the README stills to WebP.
//   node render.mjs film en|zh [--from S --to S]   → out/promo-<lang>.mp4
//   node render.mjs frames en 2,5.5,17             → out/frame-<lang>-<t>.png (spot checks)
//   node render.mjs gif en 18 6                    → out/loop-<lang>.gif (start s, length s)
//   node render.mjs stills en|zh                   → out/stills/<name>-<lang>.webp
//   node render.mjs xhs                            → out/xhs/xhs-<n>.png (Xiaohongshu, 1620×2160)
//   node render.mjs serve                          → preview URL for film.html / stills.html
// Fonts come from Google Fonts, so rendering needs a network connection.
import { chromium } from "playwright-core";
import { spawn, execFileSync } from "node:child_process";
import { mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import http from "node:http";
import { readFile } from "node:fs/promises";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const out = path.join(here, "out");
mkdirSync(path.join(out, "stills"), { recursive: true });
mkdirSync(path.join(out, "xhs"), { recursive: true });
const FPS = 60;

/** The app's own icon, served as assets/app-icon.png. */
const appIcon = path.join(here, "../App/Resources/Assets.xcassets/AppIcon.appiconset/icon_512.png");

/** ES modules don't load from file://, so serve this folder on a local port. */
function serve(port = 0) {
  const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".png": "image/png" };
  const server = http.createServer(async (req, res) => {
    const route = decodeURIComponent(new URL(req.url, "http://x").pathname);
    const file = route === "/assets/app-icon.png" ? appIcon : path.join(here, route);
    if (file !== appIcon && !file.startsWith(here)) return res.writeHead(403).end();
    let body;
    try {
      body = await readFile(file);
    } catch {
      return res.writeHead(404).end();
    }
    res.writeHead(200, { "content-type": types[path.extname(file)] ?? "application/octet-stream" });
    res.end(body);
  });
  return new Promise((ok) => server.listen(port, "127.0.0.1", () => ok(server)));
}

async function openPage(server, file, query, { width = 1920, height = 1080, scale = 1 } = {}) {
  const browser = await chromium.launch({ channel: "chrome" });
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: scale });
  page.on("pageerror", (e) => { console.error("page error:", e.message); process.exitCode = 1; });
  await page.goto(`http://127.0.0.1:${server.address().port}/${file}?${query}`);
  await page.evaluate(() => (window.FILM ?? window.STILLS).ready);
  return { browser, page };
}

async function film(server, lang, from, to) {
  const { browser, page } = await openPage(server, "film.html", `lang=${lang}&render`);
  const duration = await page.evaluate(() => window.FILM.duration);
  const start = from ?? 0;
  const end = to ?? duration;
  const file = path.join(out, from == null ? `promo-${lang}.mp4` : `promo-${lang}-${start}-${end}.mp4`);
  const ffmpeg = spawn("ffmpeg", [
    "-y", "-loglevel", "error", "-f", "image2pipe", "-framerate", String(FPS), "-i", "-",
    "-c:v", "libx264", "-preset", "slow", "-crf", "22", "-pix_fmt", "yuv420p", "-movflags", "+faststart", file,
  ], { stdio: ["pipe", "inherit", "inherit"] });
  const frames = Math.round((end - start) * FPS);
  for (let i = 0; i < frames; i++) {
    await page.evaluate((t) => window.FILM.seek(t), start + i / FPS);
    const png = await page.screenshot({ type: "jpeg", quality: 95 });
    if (!ffmpeg.stdin.write(png)) await new Promise((ok) => ffmpeg.stdin.once("drain", ok));
    if (i % 300 === 0) console.log(`${lang}: frame ${i}/${frames}`);
  }
  ffmpeg.stdin.end();
  await new Promise((ok, fail) => ffmpeg.on("close", (code) => (code === 0 ? ok() : fail(new Error(`ffmpeg exited ${code}`)))));
  await browser.close();
  console.log("wrote", file);
}

async function frames(server, lang, times) {
  const { browser, page } = await openPage(server, "film.html", `lang=${lang}&render`);
  for (const t of times) {
    await page.evaluate((s) => window.FILM.seek(s), t);
    const file = path.join(out, `frame-${lang}-${t}.png`);
    await page.screenshot({ path: file });
    console.log("wrote", file);
  }
  await browser.close();
}

function gif(lang, start, length) {
  const src = path.join(out, `promo-${lang}.mp4`);
  const file = path.join(out, `loop-${lang}.gif`);
  const filters = `fps=20,scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=bayer:bayer_scale=4`;
  execFileSync("ffmpeg", ["-y", "-loglevel", "error", "-ss", String(start), "-t", String(length), "-i", src, "-vf", filters, "-loop", "0", file]);
  console.log("wrote", file);
}

async function stills(server, lang) {
  const { browser, page } = await openPage(server, "stills.html", `lang=${lang}&render`, { width: 1600, height: 1000, scale: 1.5 });
  const names = await page.evaluate(() => window.STILLS.names);
  for (const name of names) {
    await page.evaluate((n) => window.STILLS.show(n), name);
    const png = path.join(out, "stills", `${name}-${lang}.png`);
    await page.screenshot({ path: png });
    execFileSync("cwebp", ["-quiet", "-q", "90", png, "-o", png.replace(/\.png$/, ".webp")]);
    console.log("wrote", png.replace(/\.png$/, ".webp"));
  }
  await browser.close();
}

async function xhs(server) {
  const { browser, page } = await openPage(server, "xhs.html", "lang=zh&render", { width: 1080, height: 1440, scale: 1.5 });
  for (const name of await page.evaluate(() => window.STILLS.names)) {
    await page.evaluate((n) => window.STILLS.show(n), name);
    const file = path.join(out, "xhs", `${name}.png`);
    await page.screenshot({ path: file });
    console.log("wrote", file);
  }
  await browser.close();
}

const [mode, lang = "en", ...rest] = process.argv.slice(2);
const flag = (name) => { const i = rest.indexOf(name); return i < 0 ? undefined : Number(rest[i + 1]); };
if (mode === "serve") {
  const server = await serve(4173);
  console.log(`film:   http://127.0.0.1:${server.address().port}/film.html?lang=en`);
  console.log(`stills: http://127.0.0.1:${server.address().port}/stills.html?lang=en#hero`);
  await new Promise(() => {});
}
const server = await serve();
try {
  if (mode === "film") await film(server, lang, flag("--from"), flag("--to"));
  else if (mode === "frames") await frames(server, lang, rest[0].split(",").map(Number));
  else if (mode === "gif") gif(lang, Number(rest[0] ?? 18), Number(rest[1] ?? 6));
  else if (mode === "stills") await stills(server, lang);
  else if (mode === "xhs") await xhs(server);
  else throw new Error("usage: node render.mjs film|frames|gif|stills <en|zh> … | serve");
} finally {
  server.close();
}
