/** Fails the build when the generated site breaks one of the rules below. Runs in `npm run build`. */
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import sharp from 'sharp';
import { DIST, resolveInDist } from './serve-dist.mjs';

const SITE = 'https://lastlogged.com';
const problems = [];
const fail = (where, what) => problems.push(`${where}: ${what}`);

const files = readdirSync(DIST, { recursive: true }).filter((f) => statSync(join(DIST, f)).isFile());
const pages = files.filter((f) => f.endsWith('.html'));
const sitemap = files.filter((f) => /^sitemap-\d+\.xml$/.test(f)).map((f) => readFileSync(join(DIST, f), 'utf8')).join('');
const listed = new Set([...sitemap.matchAll(/<loc>(.*?)<\/loc>/g)].map((m) => m[1]));

const decode = (text) =>
  text.replace(/&#(\d+);|&#x([\da-f]+);/gi, (_, d, h) => String.fromCodePoint(d ? Number(d) : parseInt(h, 16)))
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');
const squash = (text) => decode(text).replace(/\s+/g, ' ').trim();

for (const file of files.filter((f) => /\.(html|js|xml|txt|json|webmanifest)$/.test(f))) {
  const text = readFileSync(join(DIST, file), 'utf8');
  if (/aggregateRating|"@type":\s*"(Review|AggregateRating|Rating)"/i.test(text)) {
    fail(file, 'contains rating or review structured data. The app has no verified ratings to publish.');
  }
}
for (const file of files.filter((f) => f.endsWith('.md'))) fail(file, 'notes are being published');

for (const page of pages) {
  const html = readFileSync(join(DIST, page), 'utf8');
  const route = `/${relative(DIST, join(DIST, page))}`.replace(/index\.html$/, '');
  const noindex = /<meta name="robots" content="noindex"/.test(html);
  const canonical = html.match(/<link rel="canonical" href="(.*?)"/)?.[1];

  if (noindex) {
    if (listed.has(SITE + route) || listed.has(SITE + route.replace('.html', '/'))) fail(page, 'is noindex but in the sitemap');
    if (canonical) fail(page, 'is noindex but has a canonical URL');
  } else if (!canonical || !listed.has(canonical)) {
    fail(page, `canonical ${canonical} is not in the sitemap`);
  } else if (canonical !== SITE + route) {
    fail(page, `canonical ${canonical} is not its own address`);
  }

  for (const [tag, count] of [['main', 1], ['h1', 1]]) {
    const found = html.match(new RegExp(`<${tag}[\\s>]`, 'g'))?.length ?? 0;
    if (found !== count) fail(page, `has ${found} <${tag}> elements`);
  }

  // Emoji render differently everywhere and are read aloud by name.
  const emoji = html.match(/\p{Emoji_Presentation}|\p{Emoji}\uFE0F/u);
  if (emoji) fail(page, `contains the emoji ${emoji[0]}`);

  for (const [, attribute, url] of html.matchAll(/\s(src|srcset|href)="([^"#?]+)[^"]*"/g)) {
    if (/^(mailto|tel):/.test(url)) continue;
    if (url.startsWith('/')) {
      if (!resolveInDist(url)) fail(page, `links to ${url}, which doesn't exist`);
    } else if (attribute !== 'href') {
      fail(page, `loads ${url} from another host`);
    }
  }
  for (const [tag] of html.matchAll(/<link[^>]+rel="(?:stylesheet|preload|preconnect)"[^>]*>/g)) {
    if (/href="(https?:)?\/\//.test(tag)) fail(page, `loads ${tag} from another host`);
  }

  const blocks = [...html.matchAll(/<script type="application\/ld\+json">(.*?)<\/script>/gs)].map((m) => JSON.parse(m[1]));
  const hasApp = blocks.some((b) => b['@type'] === 'SoftwareApplication');
  if (hasApp !== (route === '/')) fail(page, 'SoftwareApplication data belongs on the home page only');
  const visible = squash(html.replace(/<(script|style|template)\b.*?<\/\1>/gs, ' ').replace(/<[^>]+>/g, ' '));
  for (const { mainEntity } of blocks.filter((b) => b['@type'] === 'FAQPage')) {
    for (const item of mainEntity) {
      for (const text of [item.name, item.acceptedAnswer.text]) {
        if (!visible.includes(squash(text))) fail(page, `FAQ data not on the page: "${text.slice(0, 60)}"`);
      }
    }
  }
}

for (const [name, width, height, maxKb] of [
  ['og-image.png', 1200, 630, 300],
  ['apple-touch-icon.png', 180, 180, 100],
  ['icon-192.png', 192, 192, 100],
  ['icon-512.png', 512, 512, 300],
]) {
  try {
    const size = statSync(join(DIST, name)).size;
    if (size === 0) throw new Error('is empty');
    if (size > maxKb * 1024) fail(name, `is ${Math.round(size / 1024)} KB, over ${maxKb}`);
    const meta = await sharp(join(DIST, name)).metadata();
    if (meta.format !== 'png' || meta.width !== width || meta.height !== height) {
      fail(name, `is ${meta.format} ${meta.width}x${meta.height}, expected png ${width}x${height}`);
    }
  } catch (error) {
    fail(name, error.message);
  }
}

if (problems.length) {
  console.error(`Site check failed:\n${problems.map((p) => `  - ${p}`).join('\n')}`);
  process.exit(1);
}
console.log(`Site check passed: ${pages.length} pages, ${listed.size} in the sitemap.`);
