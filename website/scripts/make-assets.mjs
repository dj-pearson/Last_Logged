/**
 * Regenerates the committed images in public/: touch and manifest icons from the
 * iOS app icon, favicon.ico from favicon.svg, and the 1200x630 share image from
 * the built home page. Run `npm run build && npm run assets` after a brand change.
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';
import sharp from 'sharp';
import { serveDist } from './serve-dist.mjs';

const path = (relative) => fileURLToPath(new URL(relative, import.meta.url));
const appIcon = path('../../LastLogged/Assets.xcassets/AppIcon.appiconset/AppIcon.png');

for (const [size, name] of [[180, 'apple-touch-icon'], [192, 'icon-192'], [512, 'icon-512']]) {
  await sharp(appIcon).resize(size, size).png({ compressionLevel: 9 }).toFile(path(`../public/${name}.png`));
}

// An .ico is a small directory in front of one or more PNGs.
const sizes = [16, 32, 48];
const favicon = readFileSync(path('../public/favicon.svg'));
const images = await Promise.all(
  sizes.map((size) => sharp(favicon, { density: 72 * (size / 32) * 4 }).resize(size, size).png().toBuffer())
);
const header = Buffer.alloc(6 + 16 * sizes.length);
header.writeUInt16LE(1, 2);
header.writeUInt16LE(sizes.length, 4);
let offset = header.length;
images.forEach((image, index) => {
  const at = 6 + 16 * index;
  header.writeUInt8(sizes[index], at);
  header.writeUInt8(sizes[index], at + 1);
  header.writeUInt16LE(1, at + 4);
  header.writeUInt16LE(32, at + 6);
  header.writeUInt32LE(image.length, at + 8);
  header.writeUInt32LE(offset, at + 12);
  offset += image.length;
});
writeFileSync(path('../public/favicon.ico'), Buffer.concat([header, ...images]));

const site = await serveDist();
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 1200, height: 900 }, deviceScaleFactor: 2 });
  await page.goto(site.url);
  await page.evaluate(() => document.fonts.ready);
  const phone = (await page.locator('.hero-phone .phone').screenshot({ omitBackground: true })).toString('base64');
  const font = readFileSync(
    path('../node_modules/@fontsource-variable/gabarito/files/gabarito-latin-wght-normal.woff2')
  ).toString('base64');
  const card = await browser.newPage({ viewport: { width: 1200, height: 630 } });
  await card.setContent(`<!doctype html><style>
    @font-face { font-family: G; src: url(data:font/woff2;base64,${font}); font-weight: 400 900; }
    body { margin: 0; width: 1200px; height: 630px; overflow: hidden; position: relative; background: #0f5f55; color: #fff; font-family: G; }
    .name { position: absolute; left: 72px; top: 60px; display: flex; align-items: center; gap: 16px; font-size: 34px; font-weight: 700; }
    .name svg { width: 52px; }
    h1 { position: absolute; left: 68px; top: 200px; margin: 0; font-size: 136px; line-height: .95; letter-spacing: -.03em; }
    p { position: absolute; left: 72px; bottom: 60px; margin: 0; font-size: 32px; color: #cfe8e2; }
    img { position: absolute; right: 72px; top: 56px; width: 376px; }
  </style><div class="name">${favicon}Last Logged</div><h1>When did<br>I last&hellip;?</h1>
  <p>It remembers, so you don&rsquo;t have to.</p><img src="data:image/png;base64,${phone}" alt="">`);
  await card.evaluate(() => document.fonts.ready);
  const shot = await card.screenshot();
  await sharp(shot).png({ palette: true, quality: 90, compressionLevel: 9 }).toFile(path('../public/og-image.png'));
} finally {
  await browser.close();
  site.close();
}
