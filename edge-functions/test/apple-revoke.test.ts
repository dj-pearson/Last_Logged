import crypto from 'node:crypto';
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';

process.env.RATE_LIMIT_STORE = 'memory';
const AUTH_ID = '4bedb450-8ef2-41e9-b475-0800200c9a66';
const CODE = 'c1a2b3-secret-code';
const REFRESH = 'r9z8y7-secret-refresh';

const db = vi.hoisted(() => ({
  auth: { getUser: vi.fn(), admin: { deleteUser: vi.fn() } },
  from: vi.fn(),
  rpc: vi.fn(),
}));
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { createApp } = await import('../src/app.js');
const app = createApp();
const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const p8 = privateKey.export({ type: 'pkcs8', format: 'pem' }) as string;

let nextIp = 0;
const remove = (body?: string) =>
  app.request('/delete-account', {
    method: 'POST',
    headers: {
      Authorization: 'Bearer token',
      'x-forwarded-for': `10.4.0.${++nextIp}`,
      ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
    },
    body,
  });
const withCode = JSON.stringify({ apple_authorization_code: CODE });

/** Apple's two endpoints, as strict about their input as Apple's documentation says it is. */
function fakeApple() {
  const state = { codes: new Set([CODE]), live: new Set<string>(), calls: [] as string[] };
  const refuse = (error: string) =>
    new Response(JSON.stringify({ error, error_description: `echo ${CODE}` }), { status: 400 });

  const trusted = (secret: string | null) => {
    const [head, payload, signature] = (secret ?? '').split('.');
    const read = (part: string) => JSON.parse(Buffer.from(part, 'base64url').toString());
    const { iss, sub, aud, iat, exp } = read(payload);
    const now = Date.now() / 1000;
    expect(read(head)).toEqual({ alg: 'ES256', kid: 'SIWAKEY123' });
    return (
      crypto.verify('sha256', Buffer.from(`${head}.${payload}`), { key: publicKey, dsaEncoding: 'ieee-p1363' },
        Buffer.from(signature, 'base64url')) &&
      iss === 'TEAM123456' && sub === 'com.pearsonmedia.lastlogged' && aud === 'https://appleid.apple.com' &&
      iat <= now && exp > now && exp - iat <= 15_777_000
    );
  };

  const handler = async (url: string, init: RequestInit) => {
    state.calls.push(url);
    const form = new URLSearchParams(init.body as string);
    expect(init.method).toBe('POST');
    if (form.get('client_id') !== 'com.pearsonmedia.lastlogged' || !trusted(form.get('client_secret'))) {
      return refuse('invalid_client');
    }
    if (url === 'https://appleid.apple.com/auth/token') {
      if (form.get('grant_type') !== 'authorization_code') return refuse('unsupported_grant_type');
      if (!state.codes.delete(form.get('code') ?? '')) return refuse('invalid_grant');
      state.live.add(REFRESH);
      return new Response(JSON.stringify({ access_token: 'a', refresh_token: REFRESH, id_token: 'i' }));
    }
    if (url === 'https://appleid.apple.com/auth/revoke') {
      expect(form.get('token_type_hint')).toBe('refresh_token');
      state.live.delete(form.get('token') ?? '');
      return new Response(null, { status: 200 });
    }
    throw new Error(`unexpected request to ${url}`);
  };
  return { state, handler };
}

describe('POST /delete-account with an Apple authorization code', () => {
  const fetchMock = vi.fn();
  let apple: ReturnType<typeof fakeApple>;
  let snapshot: NodeJS.ProcessEnv;
  let output: string[];

  beforeEach(() => {
    vi.clearAllMocks();
    fetchMock.mockReset();
    snapshot = { ...process.env };
    delete process.env.APPLE_SIGN_IN_CLIENT_ID;
    delete process.env.APNS_BUNDLE_ID;
    process.env.APPLE_SIGN_IN_TEAM_ID = 'TEAM123456';
    process.env.APPLE_SIGN_IN_KEY_ID = 'SIWAKEY123';
    process.env.APPLE_SIGN_IN_KEY_CONTENT = Buffer.from(p8).toString('base64');

    output = [];
    for (const method of ['log', 'warn', 'error'] as const) {
      vi.spyOn(console, method).mockImplementation((line) => void output.push(String(line)));
    }
    apple = fakeApple();
    fetchMock.mockImplementation(apple.handler);
    vi.stubGlobal('fetch', fetchMock);
    db.auth.getUser.mockResolvedValue({ data: { user: { id: AUTH_ID } }, error: null });
    db.auth.admin.deleteUser.mockResolvedValue({ data: {}, error: null });
  });

  afterEach(() => {
    // Whatever happened, neither secret may be in the log.
    expect(output.join('\n')).not.toMatch(/secret-code|secret-refresh|PRIVATE KEY/);
    process.env = snapshot;
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  const logged = (event: string) => output.find((line) => line.includes(`"${event}"`));

  it('exchanges the code and revokes the token, after the account is gone', async () => {
    const res = await remove(withCode);
    expect(res.status).toBe(200);
    await expect(res.json()).resolves.toEqual({ success: true });
    expect(apple.state.calls).toEqual(['https://appleid.apple.com/auth/token', 'https://appleid.apple.com/auth/revoke']);
    expect(apple.state.live.size).toBe(0);
    expect(logged('apple_token_revoked')).toBeDefined();
    expect(db.auth.admin.deleteUser.mock.invocationCallOrder[0]).toBeLessThan(fetchMock.mock.invocationCallOrder[0]);
  });

  it('uses the push team when no other is set', async () => {
    delete process.env.APPLE_SIGN_IN_TEAM_ID;
    process.env.APNS_TEAM_ID = 'TEAM123456';
    await remove(withCode);
    expect(logged('apple_token_revoked')).toBeDefined();
  });

  it('leaves the sign-in alone when the account could not be deleted', async () => {
    db.auth.admin.deleteUser.mockResolvedValue({ data: null, error: { status: 500, message: 'no' } });
    expect((await remove(withCode)).status).toBe(500);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('still revokes on a retry after the account went away', async () => {
    db.auth.getUser.mockResolvedValue({ data: { user: null }, error: { status: 403, code: 'user_not_found' } });
    expect((await remove(withCode)).status).toBe(200);
    expect(logged('apple_token_revoked')).toBeDefined();
  });

  it('asks Apple nothing when the caller is not signed in', async () => {
    db.auth.getUser.mockResolvedValue({ data: { user: null }, error: { status: 403, code: 'bad_jwt' } });
    expect((await remove(withCode)).status).toBe(401);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it.each([
    ['no body', undefined],
    ['an empty body', ''],
    ['broken JSON', '{'],
    ['null', 'null'],
    ['no code', '{}'],
    ['a code that is not text', '{"apple_authorization_code": 5}'],
    ['an empty code', '{"apple_authorization_code": ""}'],
    ['an absurdly long code', JSON.stringify({ apple_authorization_code: 'x'.repeat(5000) })],
  ])('deletes the account with %s', async (_label, body) => {
    expect((await remove(body)).status).toBe(200);
    expect(db.auth.admin.deleteUser).toHaveBeenCalledOnce();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  describe('still answers 200 when', () => {
    it('the code was used before', async () => {
      apple.state.codes.clear();
      expect((await remove(withCode)).status).toBe(200);
      expect(logged('apple_revoke_failed')).toContain('/auth/token answered 400 (invalid_grant)');
      expect(apple.state.calls).toHaveLength(1);
    });

    it('Apple does not know our key', async () => {
      process.env.APPLE_SIGN_IN_TEAM_ID = 'WRONGTEAM1';
      expect((await remove(withCode)).status).toBe(200);
      expect(logged('apple_revoke_failed')).toContain('invalid_client');
    });

    it.each([
      ['Apple cannot be reached', () => Promise.reject(new Error('socket hang up'))],
      ['Apple does not answer in time', () => Promise.reject(new DOMException('timed out', 'TimeoutError'))],
      ['Apple answers with a web page', () => Promise.resolve(new Response(`<html>${CODE}</html>`))],
      ['Apple sends no refresh token', () => Promise.resolve(new Response('{"access_token":"a"}'))],
    ])('%s', async (_label, answer) => {
      fetchMock.mockImplementation(answer);
      expect((await remove(withCode)).status).toBe(200);
      expect(logged('apple_revoke_failed')).toBeDefined();
    });

    it.each([
      ['nothing is configured', { APPLE_SIGN_IN_KEY_ID: '', APPLE_SIGN_IN_KEY_CONTENT: '' }, 'apple_revoke_skipped'],
      ['the key ID is missing', { APPLE_SIGN_IN_KEY_ID: '' }, 'apple_revoke_failed'],
      ['the key is not a key', { APPLE_SIGN_IN_KEY_CONTENT: 'aGVsbG8=' }, 'apple_revoke_failed'],
    ])('%s', async (_label, env, event) => {
      Object.assign(process.env, env);
      expect((await remove(withCode)).status).toBe(200);
      expect(logged(event)).toBeDefined();
      expect(fetchMock).not.toHaveBeenCalled();
    });
  });

  it('gives Apple a deadline', async () => {
    await remove(withCode);
    for (const [, init] of fetchMock.mock.calls) expect(init.signal).toBeInstanceOf(AbortSignal);
  });
});
