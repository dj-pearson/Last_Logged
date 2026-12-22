/**
 * Regenerates store-listing/graphics: the 512px Play icon from the iOS app icon,
 * and the 1024x500 Play feature graphic. Uses the website's dev dependencies:
 *
 *   (cd website && npm ci) && node scripts/make-store-graphics.mjs
 *
 * The feature graphic keeps everything near the center, because Play crops the
 * edges in some places, and shows no device, badge or price, which Play forbids.
 */
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const require = createRequire(`${root}website/package.json`);
const { chromium } = require('playwright');
const sharp = require('sharp');
const out = `${root}store-listing/graphics`;
const data = (file, type) => `data:${type};base64,${readFileSync(file).toString('base64')}`;
const icon = (name) =>
  readFileSync(`${root}website/node_modules/@phosphor-icons/core/assets/fill/${name}-fill.svg`, 'utf8');

const font = data(
  `${root}website/node_modules/@fontsource-variable/gabarito/files/gabarito-latin-wght-normal.woff2`,
  'font/woff2'
);

// Play wants 32 bits per pixel, and rounds the corners itself.
await sharp(`${root}LastLogged/Assets.xcassets/AppIcon.appiconset/AppIcon.png`)
  .resize(512, 512)
  .ensureAlpha()
  .png({ compressionLevel: 9 })
  .toFile(`${out}/play-icon-512.png`);

// Days since the last log, against the interval the person chose.
const rows = [
  { icon: 'fan', name: 'Furnace filter', days: 97, every: 90, state: 'Overdue', mark: 'warning', color: '#ffb4a8' },
  { icon: 'engine', name: 'Oil change', days: 71, every: 90, state: 'Due soon', mark: 'clock', color: '#ffd98a' },
  { icon: 'paw-print', name: 'Flea treatment', days: 6, every: 30, state: 'On track', mark: 'check-circle', color: '#bdeadf' },
];
const width = (row) => Math.min(100, (row.days / row.every) * 100);

const featureGraphic = `<!doctype html><meta charset="utf-8"><style>
  @font-face { font-family: G; src: url(${font}); font-weight: 400 900; }
  * { box-sizing: border-box; margin: 0; }
  body { width: 1024px; height: 500px; background: #0f5f55; color: #fff; font-family: G; display: grid; place-content: center; }
  main { width: 744px; }
  h1 { font-size: 88px; font-weight: 700; line-height: 1; letter-spacing: -.03em; margin-bottom: 40px; }
  .row { display: grid; grid-template-columns: 34px 180px 1fr 82px 128px; align-items: center; column-gap: 14px; height: 60px; font-size: 25px; }
  .row + .row { border-top: 1px solid #2b776c; }
  svg { display: block; width: 100%; fill: currentColor; }
  .track { height: 12px; border-radius: 6px; background: #0a463f; }
  .fill { height: 12px; border-radius: 6px; background: var(--c); }
  .days { text-align: right; font-variant-numeric: tabular-nums; }
  .state { display: flex; align-items: center; gap: 7px; color: var(--c); font-size: 21px; white-space: nowrap; }
  .state svg { width: 24px; }
</style><main><h1>When did I last&hellip;?</h1>${rows
  .map(
    (row) => `<div class="row" style="--c:${row.color}">${icon(row.icon)}<span>${row.name}</span>
      <div class="track"><div class="fill" style="width:${width(row)}%"></div></div>
      <span class="days">${row.days} days</span><span class="state">${icon(row.mark)}${row.state}</span></div>`
  )
  .join('')}</main>`;

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 1024, height: 500 } });
  await page.setContent(featureGraphic);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: `${out}/play-feature-graphic.png` });
} finally {
  await browser.close();
}
console.log(`Wrote ${out}/play-feature-graphic.png and play-icon-512.png`);
