/**
 * Password reset and email confirmation, in a browser, against a mocked auth
 * server. Builds its own copy of the site, configured for that server.
 */
import AxeBuilder from '@axe-core/playwright';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { chromium } from 'playwright';
import { serveDist } from './serve-dist.mjs';

const AUTH = 'https://auth.example.test';
const ANON_KEY = 'anon-key-for-tests';
const TOKEN = 'pkce_0123456789abcdef0123456789abcdef0123456789abcdef01234567';
const JWT = 'header.payload.signature';
const problems = [];

const dir = mkdtempSync(join(tmpdir(), 'lastlogged-auth-'));
const env = { ...process.env, PUBLIC_SUPABASE_URL: AUTH, PUBLIC_SUPABASE_ANON_KEY: ANON_KEY };
const built = spawnSync('npx', ['astro', 'build', '--outDir', dir], { env, encoding: 'utf8' });
if (built.status !== 0) {
  console.error(built.stdout, built.stderr);
  process.exit(1);
}

const site = await serveDist(dir);
const browser = await chromium.launch();

/** `replies` maps "POST /verify" and so on to [status, body], a list of those, or 'offline'. */
async function visit(name, path, replies, steps) {
  const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const page = await context.newPage();
  page.setDefaultTimeout(5000);
  const calls = [];
  const check = (ok, what) => ok || problems.push(`${name}: ${what}`);
  page.on('console', (m) => {
    if (m.type() === 'error' && !/status of [45]|ERR_FAILED/.test(m.text())) problems.push(`${name}: ${m.text()}`);
  });
  page.on('request', (r) => {
    if (![new URL(site.url).origin, new URL(AUTH).origin].includes(new URL(r.url()).origin)) problems.push(`${name}: requested ${r.url()}`);
  });
  await page.route(`${AUTH}/**`, async (route) => {
    const request = route.request();
    const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' };
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: cors });
    const url = new URL(request.url());
    const key = `${request.method()} ${url.pathname.replace('/auth/v1', '')}`;
    calls.push({ key, headers: request.headers(), body: request.postDataJSON() });
    let reply = replies[key] ?? [204, null];
    if (Array.isArray(reply[0])) reply = reply.length > 1 ? reply.shift() : reply[0];
    if (reply === 'offline' || reply[0] === 'offline') return route.abort();
    return route.fulfill({ status: reply[0], headers: cors, contentType: 'application/json', body: JSON.stringify(reply[1]) });
  });

  try {
    const response = await page.goto(site.url + path);
    await page.evaluate(() => document.fonts.ready);
    const policy = response.headers()['content-security-policy'];
    check(policy.includes(`connect-src ${AUTH};`), `connect-src is wrong: ${policy}`);
    check(response.headers()['referrer-policy'] === 'no-referrer', 'referrer policy');
    const address = await page.evaluate(() => location.href);
    check(!/[?#]/.test(address), `the link's secrets stay in the address: ${address}`);
    const heading = (text) => page.getByRole('heading', { level: 1, name: text, exact: true }).waitFor();
    await steps({ page, calls, check, heading });
    const { violations } = await new AxeBuilder({ page }).analyze();
    for (const v of violations) check(false, `axe ${v.id}: ${v.nodes[0].target}`);
    if (process.env.SHOTS) await page.screenshot({ path: join(process.env.SHOTS, `auth-${name.replace(/\W+/g, '-')}.png`), fullPage: true });
  } catch (error) {
    check(false, error.message.split('\n')[0]);
  }
  await context.close();
}

const RESET = '/auth/reset-password/';
const CONFIRM = '/auth/confirmed/';
const reset = `${RESET}?token_hash=${TOKEN}&type=recovery`;
const confirm = `${CONFIRM}?token_hash=${TOKEN}&type=signup`;
const EXPIRED = [403, { error_code: 'otp_expired', msg: 'Email link is invalid or has expired' }];
const REDEEMED = [200, { access_token: JWT }];
const GONE = 'This link no longer works';
const BROKEN = 'This link isn\u2019t complete';

const save = async (page, password) => {
  await page.getByLabel('New password').fill(password);
  await page.getByRole('button', { name: 'Save password' }).click();
};
const alertSays = (page, text) => page.getByRole('alert').filter({ hasText: text }).waitFor();

try {
  await visit('reset succeeds', reset, { 'POST /verify': REDEEMED, 'PUT /user': [200, {}] }, async ({ page, calls, check, heading }) => {
    await heading('Set a new password');
    check(calls.length === 0, 'opening the link must not use it up');
    await save(page, 'Correct7horse');
    await heading('Your password is changed');
    check(await page.evaluate(() => document.activeElement.tagName === 'H1'), 'focus does not move to the result');
    const [verify, update] = calls;
    check(verify.body.token_hash === TOKEN && verify.body.type === 'recovery', 'sends the wrong token');
    check(verify.headers.apikey === ANON_KEY && !verify.headers.referer, 'headers of /verify');
    check(update.headers.authorization === `Bearer ${JWT}` && update.body.password === 'Correct7horse', 'sends the wrong password request');
    await page.waitForTimeout(100);
    check(calls[2]?.key === 'POST /logout', 'leaves a session behind');
    check(!(await page.content()).includes(TOKEN), 'the token is in the page');
  });

  await visit('reset enforces the rules', reset, {}, async ({ page, calls, check }) => {
    for (const weak of ['Ab1', 'alllower1', 'ALLUPPER1', 'NoNumbersHere']) {
      await save(page, weak);
      await alertSays(page, 'missing something');
    }
    await save(page, `Aa1${'x'.repeat(80)}`);
    await alertSays(page, 'longer than');
    check(calls.length === 0, 'sends a password that breaks the rules');
    check((await page.locator('[data-rule].met').count()) === 4, 'rules that are met are not ticked');
    await page.getByLabel('Show password').check();
    check((await page.getByLabel('New password').getAttribute('type')) === 'text', 'Show password does nothing');
  });

  await visit('reset link expired or used', reset, { 'POST /verify': EXPIRED }, async ({ page, heading }) => {
    await save(page, 'Correct7horse');
    await heading(GONE);
  });

  await visit('reset keeps the session for a second try', reset, {
    'POST /verify': REDEEMED,
    'PUT /user': [[422, { error_code: 'same_password' }], [422, { error_code: 'weak_password' }], [200, {}]],
  }, async ({ page, calls, check, heading }) => {
    await save(page, 'Correct7horse');
    await alertSays(page, 'already have');
    await save(page, 'Password1');
    await alertSays(page, 'easy to guess');
    await save(page, 'Correct8horse');
    await heading('Your password is changed');
    check(calls.filter((c) => c.key === 'POST /verify').length === 1, 'redeems the link twice');
  });

  await visit('reset survives a bad connection', reset, { 'POST /verify': [['offline'], [429, {}], [500, {}], REDEEMED], 'PUT /user': [200, {}] }, async ({ page, heading }) => {
    for (const text of ['Check your connection', 'Too many tries', 'on our side']) {
      await save(page, 'Correct7horse');
      await alertSays(page, text);
    }
    await save(page, 'Correct7horse');
    await heading('Your password is changed');
  });

  await visit('reset with a stock Supabase link', `${RESET}#access_token=${JWT}&refresh_token=r&type=recovery`, { 'PUT /user': [200, {}] }, async ({ page, calls, check, heading }) => {
    await save(page, 'Correct7horse');
    await heading('Your password is changed');
    check(calls[0].key === 'PUT /user', 'tries to redeem a link that already was');
  });

  await visit('reset, server says expired', `${RESET}#error=access_denied&error_code=otp_expired&error_description=x`, {}, ({ heading }) => heading(GONE));
  await visit('reset, server refuses without a code', `${RESET}#error=access_denied&error_description=x`, {}, ({ heading }) => heading(GONE));
  for (const [name, query] of [
    ['no token', ''],
    ['cut short', '?token_hash=pkce_01&type=recovery'],
    ['no type', `?token_hash=${TOKEN}`],
    ['a sign-up token', `?token_hash=${TOKEN}&type=signup`],
    ['markup', '?token_hash=%3Cimg%20src%3Dx%20onerror%3Dalert(1)%3E&type=recovery'],
    ['a session that is not one', '#access_token=abc&type=recovery'],
    ['a code for the phone', '?code=1234'],
  ]) {
    await visit(`reset malformed, ${name}`, RESET + query, {}, async ({ calls, check, heading }) => {
      await heading(BROKEN);
      check(calls.length === 0, 'calls the server');
    });
  }

  await visit('confirm succeeds', confirm, { 'POST /verify': REDEEMED }, async ({ page, calls, check, heading }) => {
    await heading('Confirm your email');
    check(calls.length === 0, 'opening the link must not use it up');
    if (process.env.SHOTS) await page.screenshot({ path: join(process.env.SHOTS, 'auth-confirm-start.png'), fullPage: true });
    await page.getByRole('button', { name: 'Confirm my email' }).click();
    await heading('Your email is confirmed');
    check(calls[0].body.type === 'signup', 'sends the wrong type');
  });
  await visit('confirm expired or used', confirm, { 'POST /verify': EXPIRED }, async ({ page, heading }) => {
    await page.getByRole('button', { name: 'Confirm my email' }).click();
    await heading(GONE);
  });
  await visit('confirm, server error then success', confirm, { 'POST /verify': [[500, {}], REDEEMED] }, async ({ page, heading }) => {
    await page.getByRole('button').click();
    await alertSays(page, 'on our side');
    await page.getByRole('button').click();
    await heading('Your email is confirmed');
  });
  await visit('confirm with a stock Supabase link', `${CONFIRM}#access_token=${JWT}&type=signup`, {}, ({ heading }) => heading('Your email is confirmed'));
  await visit('confirm with a stock link asked for on iPhone', `${CONFIRM}?code=1234`, {}, ({ heading }) => heading('Your email is confirmed'));
  await visit('confirm, server says expired', `${CONFIRM}?error=access_denied&error_code=otp_expired`, {}, ({ heading }) => heading(GONE));
  await visit('confirm malformed', `${CONFIRM}?token_hash=${TOKEN}&type=recovery`, {}, ({ heading }) => heading(BROKEN));
} finally {
  await browser.close();
  site.close();
  rmSync(dir, { recursive: true, force: true });
}

if (problems.length) {
  console.error(`Auth page check failed:\n${problems.map((p) => `  - ${p}`).join('\n')}`);
  process.exit(1);
}
console.log('Auth page check passed.');
