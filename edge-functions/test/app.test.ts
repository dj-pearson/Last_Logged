import { describe, it, expect, beforeEach, vi } from 'vitest';

process.env.RATE_LIMIT_STORE = 'memory';
process.env.CRON_SECRET = 'cron-secret-for-tests';

// Every database call the jobs make goes through this client, so "the job did
// not run" is observable as "nothing was called".
const db = vi.hoisted(() => {
  const query: Record<string, unknown> = {};
  for (const method of ['select', 'delete', 'update', 'eq', 'gte', 'lt', 'not', 'is', 'limit', 'order']) {
    query[method] = () => query;
  }
  query.then = (resolve: (value: unknown) => unknown) => resolve({ data: [], count: 0, error: null });
  return {
    from: vi.fn(() => query),
    rpc: vi.fn((name: string) =>
      Promise.resolve({
        data: name.startsWith('purge_') ? [{ logs: 0, trackers: 0, categories: 0 }] : [],
        error: null,
      })
    ),
  };
});
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { createApp } = await import('../src/app.js');
const app = createApp();

let nextIp = 0;
function post(path: string, authorization?: string) {
  // A fresh address per call keeps the 2-per-minute job limit out of the way.
  const headers: Record<string, string> = { 'x-forwarded-for': `10.1.0.${++nextIp}` };
  if (authorization !== undefined) headers.Authorization = authorization;
  return app.fetch(new Request(`http://localhost${path}`, { method: 'POST', headers }));
}

describe.each(['/send-reminder-digest', '/cleanup-old-data'])('assembled app: POST %s', (path) => {
  beforeEach(() => {
    db.from.mockClear();
    db.rpc.mockClear();
  });

  it.each([
    ['no Authorization header', undefined],
    ['an empty header', ''],
    ['a wrong secret of the same length', 'Bearer cron-secret-for-testz'],
    ['a shorter secret', 'Bearer x'],
    ['a longer secret', `Bearer ${'x'.repeat(500)}`],
    ['the secret without the Bearer prefix', 'cron-secret-for-tests'],
  ])('returns 401 and runs nothing with %s', async (_label, header) => {
    const res = await post(path, header);

    expect(res.status).toBe(401);
    expect(db.from).not.toHaveBeenCalled();
    expect(db.rpc).not.toHaveBeenCalled();
  });

  it('runs the job with the correct secret', async () => {
    const res = await post(path, 'Bearer cron-secret-for-tests');

    expect(res.status).toBe(200);
    await expect(res.json()).resolves.toMatchObject({ success: true });
    expect(db.rpc).toHaveBeenCalled();
  });

  it('answers 500 when the database fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    db.rpc.mockResolvedValueOnce({ data: null, error: { message: 'connection lost' } } as never);
    const res = await post(path, 'Bearer cron-secret-for-tests');
    expect(res.status).toBe(500);
    expect(await res.text()).not.toContain('connection lost');
  });

  it('refuses every caller while the secret is the .env.example placeholder', async () => {
    process.env.CRON_SECRET = 'your-cron-secret';
    try {
      expect((await post(path, 'Bearer your-cron-secret')).status).toBe(403);
      expect(db.rpc).not.toHaveBeenCalled();
    } finally {
      process.env.CRON_SECRET = 'cron-secret-for-tests';
    }
  });
});

describe('assembled app: public routes', () => {
  it('answers the liveness probe without a database call', async () => {
    db.from.mockClear();
    const res = await app.fetch(new Request('http://localhost/health/live'));
    expect(res.status).toBe(200);
    expect(db.from).not.toHaveBeenCalled();
  });
});
