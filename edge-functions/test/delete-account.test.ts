import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';

process.env.RATE_LIMIT_STORE = 'memory';
const AUTH_ID = '4bedb450-8ef2-41e9-b475-0800200c9a66';

const db = vi.hoisted(() => ({
  auth: { getUser: vi.fn(), admin: { deleteUser: vi.fn() } },
  from: vi.fn(),
  rpc: vi.fn(),
}));
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { createApp } = await import('../src/app.js');
const app = createApp();

let nextIp = 0;
const remove = (headers: Record<string, string> = { Authorization: 'Bearer token' }) =>
  app.request('/delete-account', {
    method: 'POST',
    headers: { 'x-forwarded-for': `10.3.0.${++nextIp}`, ...headers },
  });

describe('POST /delete-account', () => {
  const fetchMock = vi.fn();

  beforeEach(() => {
    vi.clearAllMocks();
    vi.spyOn(console, 'error').mockImplementation(() => {});
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    vi.stubGlobal('fetch', fetchMock);
    db.auth.getUser.mockResolvedValue({ data: { user: { id: AUTH_ID } }, error: null });
    db.auth.admin.deleteUser.mockResolvedValue({ data: {}, error: null });
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    delete process.env.REVENUECAT_SECRET_API_KEY;
  });

  it('deletes the auth user and reports success', async () => {
    const res = await remove();
    expect(res.status).toBe(200);
    await expect(res.json()).resolves.toEqual({ success: true });
    expect(db.auth.admin.deleteUser.mock.calls).toEqual([[AUTH_ID]]);
    // The rest goes by cascade, so a missing profile row changes nothing.
    expect(db.from).not.toHaveBeenCalled();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it.each([
    ['the database refuses', { status: 500, message: 'Database error deleting user' }],
    ['the service key is wrong', { status: 401, message: 'Invalid API key' }],
    ['the auth server is unreachable', { status: 0, message: 'fetch failed' }],
  ])('answers 500 when %s', async (_label, error) => {
    db.auth.admin.deleteUser.mockResolvedValue({ data: { user: null }, error });
    const res = await remove();
    expect(res.status).toBe(500);
    await expect(res.json()).resolves.not.toHaveProperty('success');
  });

  it('answers 500 when the client throws', async () => {
    db.auth.admin.deleteUser.mockRejectedValue(new Error('socket hang up'));
    expect((await remove()).status).toBe(500);
  });

  it('counts an account that vanished in the meantime as deleted', async () => {
    db.auth.admin.deleteUser.mockResolvedValue({ data: {}, error: { status: 404, code: 'user_not_found' } });
    expect((await remove()).status).toBe(200);
  });

  it('answers a retry after a completed deletion with success', async () => {
    db.auth.getUser.mockResolvedValue({ data: { user: null }, error: { status: 403, code: 'user_not_found' } });
    const res = await remove();
    expect(res.status).toBe(200);
    expect(db.auth.admin.deleteUser).not.toHaveBeenCalled();
  });

  it.each([
    ['no header', {}, undefined, 401],
    ['an expired token', { Authorization: 'Bearer x' }, { status: 403, code: 'bad_jwt' }, 401],
    ['an auth server error', { Authorization: 'Bearer x' }, { status: 502 }, 503],
    ['no answer from the auth server', { Authorization: 'Bearer x' }, { status: 0 }, 503],
  ])('with %s deletes nothing', async (_label, headers, error, status) => {
    db.auth.getUser.mockResolvedValue({ data: { user: null }, error });
    expect((await remove(headers as Record<string, string>)).status).toBe(status);
    expect(db.auth.admin.deleteUser).not.toHaveBeenCalled();
  });

  describe('with a RevenueCat key', () => {
    beforeEach(() => {
      process.env.REVENUECAT_SECRET_API_KEY = 'sk_test';
    });

    it.each([200, 404])('deletes the customer first and accepts %i', async (status) => {
      fetchMock.mockResolvedValue(new Response('{}', { status }));
      expect((await remove()).status).toBe(200);
      const [url, init] = fetchMock.mock.calls[0];
      expect(url).toBe(`https://api.revenuecat.com/v1/subscribers/${AUTH_ID}`);
      expect(init).toMatchObject({ method: 'DELETE', headers: { Authorization: 'Bearer sk_test' } });
      expect(fetchMock.mock.invocationCallOrder[0]).toBeLessThan(
        db.auth.admin.deleteUser.mock.invocationCallOrder[0]
      );
    });

    it('stops before the account when RevenueCat fails, so the user can retry', async () => {
      fetchMock.mockResolvedValue(new Response('{}', { status: 500 }));
      expect((await remove()).status).toBe(502);
      expect(db.auth.admin.deleteUser).not.toHaveBeenCalled();
    });
  });
});
