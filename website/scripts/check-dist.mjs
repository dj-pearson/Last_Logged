/** Fails the build when the generated site breaks one of the rules below. Runs in `npm run build`. */
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import sharp from 'sharp';
import { DIST, headersFor, readHeaderRules, resolveInDist } from './serve-dist.mjs';

const SITE = 'https://lastlogged.com';
const problems = [];
const fail = (where, what) => problems.push(`${where}: ${what}`);

const files = readdirSync(DIST, { recursive: true }).filter((f) => statSync(join(DIST, f)).isFile());
const pages = files.filter((f) => f.endsWith('.html') && !f.startsWith('email/'));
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

  // The content security policy blocks both.
  for (const [, attributes, body] of html.matchAll(/<script\b([^>]*)>(.*?)<\/script\b[^>]*>/gis)) {
    if (body.trim() && !attributes.includes('application/ld+json')) fail(page, 'has an inline script');
  }
  if (/<style\b|\sstyle="|\son[a-z]+="/.test(html)) fail(page, 'has inline styles or event handlers');

  const glued = html.match(/[\p{L}\p{N}.,;:](<(?:a|strong)[\s>][^<]*)/u);
  if (glued) fail(page, `has no space before ${glued[1].slice(0, 70)}`);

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

{
  const text = readFileSync(join(DIST, '.well-known/security.txt'), 'utf8');
  for (const field of ['Contact', 'Expires', 'Canonical', 'Policy']) {
    if (!new RegExp(`^${field}: \\S`, 'm').test(text)) fail('security.txt', `has no ${field}`);
  }
  const days = (Date.parse(text.match(/^Expires: (.*)$/m)?.[1]) - Date.now()) / 86_400_000;
  if (!(days >= 30)) fail('security.txt', 'expires within 30 days. Set Expires in public/.well-known/security.txt to a date less than a year ahead.');
}

{
  const rules = readHeaderRules();
  const policyOf = (path) => headersFor(path, rules)['content-security-policy'];
  const text = readFileSync(join(DIST, '_headers'), 'utf8');
  if (text.replace(/^#.*$/gm, '').includes('__')) fail('_headers', 'has an unfilled placeholder');
  if (/unsafe-|\*[;\s]/.test(policyOf('/') + policyOf('/auth/confirmed/'))) fail('_headers', 'the content security policy is too loose');
  if (!policyOf('/').includes("connect-src 'self';")) fail('_headers', 'only /auth/ may connect to another server');
  for (const page of pages) {
    const auth = page.startsWith('auth/');
    const path = `/${page.replace(/index\.html$/, '')}`;
    if (auth && headersFor(path, rules)['referrer-policy'] !== 'no-referrer') fail(page, 'can leak a token through the referrer');
  }
}

// Every company that store-listing/app-privacy.md says receives data has to be in the policy.
{
  const listing = readFileSync(new URL('../../store-listing/app-privacy.md', import.meta.url), 'utf8');
  const table = listing.split('## Service providers')[1]?.split('\n## ')[0] ?? '';
  const names = [...table.matchAll(/^\| ([^|]+?) \|/gm)].map((m) => m[1])
    .filter((n) => n !== 'Provider' && !n.startsWith('Our own')).flatMap((n) => n.split(', '));
  if (names.length < 5) fail('app-privacy.md', 'the service provider table was not found');
  const policy = readFileSync(join(DIST, 'privacy/index.html'), 'utf8');
  for (const name of names) if (!policy.includes(`>${name}<`)) fail('privacy', `doesn't list ${name}, which app-privacy.md does`);
}

for (const kind of ['confirmation', 'recovery']) {
  const text = readFileSync(join(DIST, `email/${kind}.html`), 'utf8');
  const link = text.match(/href="\{\{ \.SiteURL \}\}([^"?]+)\?token_hash=\{\{ \.TokenHash \}\}&amp;type=\w+"/)?.[1];
  if (!link || !resolveInDist(link)) fail(`email/${kind}.html`, 'its link does not lead to a page here');
}

if (problems.length) {
  console.error(`Site check failed:\n${problems.map((p) => `  - ${p}`).join('\n')}`);
  process.exit(1);
}
console.log(`Site check passed: ${pages.length} pages, ${listed.size} in the sitemap.`);
