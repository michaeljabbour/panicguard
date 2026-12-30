// Draws the pictures in assets/ from the homepage's icon. Only needed when the icon changes: node msix/render-assets.mjs (with Playwright).
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, rmSync } from 'node:fs';
const require = createRequire(import.meta.url), { chromium } = require('playwright');
const here = new URL('.', import.meta.url).pathname, out = `${here}assets`;
const svg = readFileSync(`${here}../../site/favicon.svg`, 'utf8');
rmSync(out, { recursive: true, force: true }); mkdirSync(out);
const browser = await chromium.launch(), page = await browser.newPage();
// `fill` is how much of the shorter side the icon takes. Windows wants room around it on tiles, and none in the taskbar.
async function draw(name, w, h, fill) {
  const s = Math.round(Math.min(w, h) * fill);
  await page.setViewportSize({ width: w, height: h });
  await page.setContent(`<style>*{margin:0}body{width:${w}px;height:${h}px;display:grid;place-items:center;background:transparent}svg{display:block;width:${s}px;height:${s}px}</style>${svg}`);
  await page.screenshot({ path: `${out}/${name}.png`, omitBackground: true });
}
for (const scale of [100, 125, 150, 200, 400]) {
  const px = n => Math.round(n * scale / 100);
  await draw(`StoreLogo.scale-${scale}`, px(50), px(50), 1);
  await draw(`Square44x44Logo.scale-${scale}`, px(44), px(44), 0.8);
  await draw(`Square71x71Logo.scale-${scale}`, px(71), px(71), 0.6);
  await draw(`Square150x150Logo.scale-${scale}`, px(150), px(150), 0.5);
  await draw(`Wide310x150Logo.scale-${scale}`, px(310), px(150), 0.5);
  await draw(`Square310x310Logo.scale-${scale}`, px(310), px(310), 0.4);
}
for (const n of [16, 20, 24, 32, 48, 256]) for (const form of ['', '_altform-unplated', '_altform-lightunplated'])
  await draw(`Square44x44Logo.targetsize-${n}${form}`, n, n, 1);
await browser.close();
