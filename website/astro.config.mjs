import { defineConfig } from "astro/config";

// SITE_URL and BASE_PATH let one build serve from a domain root (Cloudflare Pages) or from a
// sub-path (GitHub Pages: https://matyle.github.io/droidMirroring-mac/).
export default defineConfig({
  site: process.env.SITE_URL ?? "https://droidmirroring.kinboard.top",
  base: process.env.BASE_PATH ?? "/",
  trailingSlash: "ignore",
});
