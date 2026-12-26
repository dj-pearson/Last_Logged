import { describe, it, expect, beforeEach, vi } from 'vitest';

process.env.RATE_LIMIT_STORE = 'memory';
process.env.REVENUECAT_WEBHOOK_AUTH = 'webhook-value';

const db = vi.hoisted(() => {
  const state = { health: { error: null as null | { message: string } } };
  const query: Record<string, unknown> = {};
  for (const method of ['select', 'limit']) query[method] = () => query;
  query.abortSignal = () => Promise.resolve(state.health);
  return { state, from: vi.fn(() => query), rpc: vi.fn() };
});
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { createApp } = await import('../src/app.js');
const app = createApp();

let nextIp = 0;
const freshIp = () => `198.51.100.${++nextIp}`;
const send = (path: string, ip: string, init: RequestInit = {}) =>
  app.request(path, { ...init, headers: { 'x-forwarded-for': ip, ...init.headers } });

beforeEach(() => {
  vi.spyOn(console, 'warn').mockImplementation(() => {});
  vi.spyOn(console, 'error').mockImplementation(() => {});
  vi.spyOn(console, 'log').mockImplementation(() => {});
});

describe('rate limits in the assembled app', () => {
  it.each(['/health', '/health/live'])('answers 200 probes of %s from one address', async (path) => {
    const ip = freshIp();
    for (let i = 0; i < 200; i++) expect((await send(path, ip)).status).toBe(200);
  });

  it('is not reset by a forged X-Forwarded-For', async () => {
    const ip = freshIp();
    for (let i = 0; i < 3; i++) expect((await send('/delete-account', ip, { method: 'POST' })).status).toBe(401);
    for (let i = 0; i < 5; i++) {
      const res = await send('/delete-account', `9.9.9.${i}, ${ip}`, { method: 'POST' });
      expect(res.status).toBe(429);
      expect(Number(res.headers.get('Retry-After'))).toBeGreaterThan(0);
      expect(Number(res.headers.get('Retry-After'))).toBeLessThanOrEqual(60);
    }
  });

  it('never throttles webhook deliveries that carry the right header', async () => {
    const ip = freshIp();
    const deliver = (Authorization: string) =>
      send('/webhooks/revenuecat', ip, { method: 'POST', headers: { Authorization }, body: '{}' });

    for (let i = 0; i < 150; i++) expect((await deliver('webhook-value')).status).toBe(400);
    const guesses = [];
    for (let i = 0; i < 61; i++) guesses.push((await deliver('guess')).status);
    expect(guesses.filter((s) => s === 401)).toHaveLength(60);
    expect(guesses.at(-1)).toBe(429);
    expect((await deliver('webhook-value')).status).toBe(400);
  });

  it('does not charge route traffic to the global budget, which covers unknown paths', async () => {
    const ip = freshIp();
    for (let i = 0; i < 20; i++) await send('/export-data', ip, { method: 'POST' });
    const first = await send('/nope', ip);
    expect(first.status).toBe(404);
    expect(first.headers.get('X-RateLimit-Remaining')).toBe('99');
    for (let i = 0; i < 99; i++) await send('/nope', ip);
    expect((await send('/nope', ip)).status).toBe(429);
  });

  it('logs a shortened address', async () => {
    const ip = '203.0.113.77';
    for (let i = 0; i < 4; i++) await send('/delete-account', ip, { method: 'POST' });
    const lines = vi.mocked(console.warn).mock.calls.map(([line]) => String(line));
    expect(lines.some((l) => l.includes('203.0.113.0/24'))).toBe(true);
    expect(lines.some((l) => l.includes(ip))).toBe(false);
  });
});

describe('POST /auth/check-rate-limit', () => {
  it('allows ten attempts, then answers 429 with Retry-After', async () => {
    const ip = freshIp();
    for (let i = 9; i >= 0; i--) {
      const res = await send('/auth/check-rate-limit', ip, { method: 'POST' });
      expect(res.status).toBe(200);
      await expect(res.json()).resolves.toEqual({ allowed: true, remaining: i });
    }
    const blocked = await send('/auth/check-rate-limit', ip, { method: 'POST' });
    expect(blocked.status).toBe(429);
    const { retryAfter } = (await blocked.json()) as { retryAfter: number };
    expect(retryAfter).toBeGreaterThan(0);
    expect(blocked.headers.get('Retry-After')).toBe(String(retryAfter));
  });
});

describe('GET /health', () => {
  it('reports a failing database without saying why', async () => {
    vi.useFakeTimers({ now: Date.now() + 60_000 });
    try {
      db.state.health = { error: { message: 'password authentication failed for user "supabase"' } };
      const res = await send('/health', freshIp());
      expect(res.status).toBe(503);
      const text = await res.text();
      expect(JSON.parse(text)).toMatchObject({ status: 'degraded', checks: { database: 'unavailable' } });
      expect(text).not.toContain('password');
      expect(String(vi.mocked(console.error).mock.calls[0][0])).toContain('password authentication failed');

      db.state.health = { error: null };
      expect((await send('/health', freshIp())).status).toBe(503);
      vi.advanceTimersByTime(5_000);
      expect((await send('/health', freshIp())).status).toBe(200);
    } finally {
      vi.useRealTimers();
    }
  });

  it('asks the database once for a burst of probes', async () => {
    vi.useFakeTimers({ now: Date.now() + 120_000 });
    try {
      db.from.mockClear();
      await Promise.all(Array.from({ length: 50 }, () => send('/health', freshIp())));
      expect(db.from).toHaveBeenCalledTimes(1);
    } finally {
      vi.useRealTimers();
    }
  });
});
