/**
 * Browser checks on the built site: axe (WCAG 2.2 AA) on every page in both
 * themes, layout at phone widths, keyboard focus, reduced motion, and the log
 * demo in the hero. Needs `npx playwright install chromium` once.
 */
import AxeBuilder from '@axe-core/playwright';
import { readdirSync } from 'node:fs';
import { chromium } from 'playwright';
import { DIST, serveDist } from './serve-dist.mjs';

const routes = readdirSync(DIST, { recursive: true })
  .filter((f) => f.endsWith('.html') && !f.startsWith('email/'))
  .map((f) => (f === '404.html' ? '/no-such-page/' : `/${f.replace(/index\.html$/, '')}`));
const problems = [];
const fail = (where, what) => problems.push(`${where}: ${what}`);

const site = await serveDist();
const browser = await chromium.launch();

async function open(route, options) {
  const context = await browser.newContext(options);
  const page = await context.newPage();
  const where = `${route} ${options.viewport.width} ${options.colorScheme ?? 'light'}`;
  // A blocked script or style shows up here.
  page.on('console', (message) => {
    if (message.type() === 'error' && !message.text().includes('status of 404')) fail(where, message.text());
  });
  page.on('pageerror', (error) => fail(where, error.message));
  page.on('request', (request) => {
    const url = request.url();
    if (!url.startsWith(site.url) && !url.startsWith('data:') && !url.startsWith('lastlogged:')) fail(where, `requested ${url}`);
  });
  await page.goto(site.url + route);
  await page.evaluate(() => document.fonts.ready);
  return { page, where, close: () => context.close() };
}

try {
  for (const route of routes) {
    for (const colorScheme of ['light', 'dark']) {
      for (const width of [1440, 390]) {
        const { page, where, close } = await open(route, { viewport: { width, height: 900 }, colorScheme });
        await page.evaluate(() => document.querySelectorAll('details').forEach((d) => (d.open = true)));
        const { violations } = await new AxeBuilder({ page })
          .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa', 'best-practice'])
          .analyze();
        for (const v of violations) {
          fail(where, `axe ${v.id}: ${v.nodes.slice(0, 3).map((n) => `${n.target} ${n.any[0]?.message ?? ''}`).join(' | ')}`);
        }
        await close();
      }
    }

    for (const width of [320, 360, 430, 768, 1024]) {
      const { page, where, close } = await open(route, { viewport: { width, height: 800 } });
      const layout = await page.evaluate(() => {
        const nav = [...document.querySelectorAll('.site-header a')].filter((a) => a.offsetParent);
        const tops = nav.map((a) => a.getBoundingClientRect()).map((r) => Math.round(r.top + r.height / 2));
        const limit = 75;
        const long = [...document.querySelectorAll('main p, main li, main dd')].filter((el) => {
          // An item laid out as columns: its paragraphs are measured themselves.
          if (el.querySelector('p')) return false;
          const ch = document.createElement('span');
          ch.textContent = '0'.repeat(100);
          ch.style.cssText = 'position:absolute;visibility:hidden';
          el.append(ch);
          const max = (ch.getBoundingClientRect().width / 100) * limit;
          ch.remove();
          return el.textContent.trim().length > limit && el.getBoundingClientRect().width > max + 1;
        });
        const small = [...document.querySelectorAll('a, button, summary')].filter((el) => {
          const box = el.getBoundingClientRect();
          const inline = getComputedStyle(el).display === 'inline';
          return el.offsetParent && !inline && (box.height < 24 || box.width < 24);
        });
        return {
          overflow: document.documentElement.scrollWidth > innerWidth,
          wraps: new Set(tops.filter((t) => Math.abs(t - tops[0]) > 3)).size > 0,
          long: long.map((el) => el.textContent.trim().slice(0, 40)),
          small: small.map((el) => el.textContent.trim().slice(0, 40)),
        };
      });
      if (layout.overflow) fail(where, 'scrolls sideways');
      if (layout.wraps) fail(where, 'header wraps');
      if (layout.long.length) fail(where, `lines over 75ch: ${layout.long.join(' | ')}`);
      if (layout.small.length) fail(where, `targets under 24px: ${layout.small.join(' | ')}`);
      await close();
    }

    const { page, where, close } = await open(route, { viewport: { width: 1280, height: 800 } });
    await page.keyboard.press('Tab');
    if ((await page.evaluate(() => document.activeElement.getAttribute('href'))) !== '#main') {
      fail(where, 'the first Tab stop is not the skip link');
    }
    const count = await page.evaluate(
      () => [...document.querySelectorAll('a, button, summary')].filter((el) => el.checkVisibility()).length
    );
    for (let i = 1; i < count; i += 1) {
      await page.keyboard.press('Tab');
      const bare = await page.evaluate(() => {
        const style = getComputedStyle(document.activeElement);
        return parseFloat(style.outlineWidth) >= 2 && style.outlineStyle === 'solid'
          ? null
          : document.activeElement.outerHTML.slice(0, 80);
      });
      if (bare) fail(where, `no focus outline on ${bare}`);
    }
    await close();
  }

  {
    const { page, where, close } = await open('/', { viewport: { width: 1280, height: 800 }, reducedMotion: 'reduce' });
    if ((await page.evaluate(() => getComputedStyle(document.documentElement).scrollBehavior)) !== 'auto') {
      fail(where, 'scrolls smoothly under reduced motion');
    }
    for (const id of ['how', 'pricing', 'faq']) {
      await page.goto(`${site.url}/#${id}`);
      const [top, header] = await page.evaluate(
        (target) => [
          document.querySelector(`#${target} h2`).getBoundingClientRect().top,
          document.querySelector('.site-header').getBoundingClientRect().bottom,
        ],
        id
      );
      if (top < header) fail(where, `#${id} heading hides under the header`);
    }
    await close();
  }

  // App links opened where the app isn't installed.
  {
    const id = '3f2b8c1e-7a45-4d0a-9c1b-5e6f7a8b9c0d';
    for (const [route, status] of [['/open', 200], [`/tracker/${id}`, 200], [`/share/${id}`, 200], ['/tracker', 404], ['/no-such-page', 404]]) {
      const { page, where, close } = await open(route, { viewport: { width: 390, height: 844 } });
      const response = await page.reload();
      if (response.status() !== status) fail(where, `answers ${response.status()}, not ${status}`);
      if (status === 200) {
        if (!(await page.locator('meta[name="robots"][content="noindex"]').count())) fail(where, 'can be indexed');
        if (route.includes(id)) {
          if ((await page.content()).includes(id)) fail(where, 'writes the tracker id into the page');
          if (response.headers()['referrer-policy'] !== 'no-referrer') fail(where, 'passes the tracker id on as a referrer');
        }
        const opened = [];
        page.on('request', (request) => opened.push(request.url()));
        await page.getByRole('link', { name: 'Open in Last Logged' }).click();
        await page.waitForTimeout(200);
        const wanted = route === '/open' ? 'lastlogged://open' : `lastlogged://tracker/${id}`;
        if (!opened.includes(wanted)) fail(where, `opens ${opened} instead of ${wanted}`);
      }
      await close();
    }
  }

  // Only the HTML rendering has buttons; a real capture replaces it.
  {
    const { page, where, close } = await open('/', { viewport: { width: 1280, height: 900 } });
    if (await page.locator('.home-screen').count()) {
      const row = page.locator('[data-tracker]').first();
      const before = await row.innerText();
      await row.getByRole('button').click();
      if (!(await row.innerText()).includes('now')) fail(where, 'logging does not update the row');
      await page.getByRole('button', { name: 'Undo' }).click();
      if ((await row.innerText()) !== before) fail(where, 'undo does not restore the row');
      if (await page.locator('[data-toast]').isVisible()) fail(where, 'the toast stays after undo');
    }
    await close();
  }
} finally {
  await browser.close();
  site.close();
}

if (problems.length) {
  console.error(`Browser check failed:\n${problems.map((p) => `  - ${p}`).join('\n')}`);
  process.exit(1);
}
console.log(`Browser check passed on ${routes.length} routes.`);
