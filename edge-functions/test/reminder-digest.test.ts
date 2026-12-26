import { describe, it, expect, beforeEach, vi } from 'vitest';

// Who is due, the local hour and the once-a-day claim are SQL, tested in
// supabase/tests/digest.test.sql and concurrency.sh. This covers the sending.
process.env.APNS_PRODUCTION = 'true';

const db = vi.hoisted(() => {
  const calls: { op: string; value?: unknown; id: string }[] = [];
  return {
    calls,
    rpc: vi.fn(),
    from: vi.fn(() => ({
      delete: () => ({ eq: async (_c: string, id: string) => (calls.push({ op: 'delete', id }), { error: null }) }),
      update: (value: unknown) => ({
        eq: async (_c: string, id: string) => (calls.push({ op: 'update', value, id }), { error: null }),
      }),
    })),
  };
});
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const push = vi.hoisted(() => ({ apns: vi.fn(), fcm: vi.fn(), fcmConfigured: true }));
vi.mock('@parse/node-apn', async (original) => {
  const real = (await original<{ default: object }>()).default;
  class Provider {
    send = push.apns;
    shutdown = async () => {};
  }
  return { default: { ...real, Provider, Notification: (real as { Notification: unknown }).Notification } };
});
vi.mock('../src/fcm.js', async (original) => ({
  ...(await original<object>()),
  isFcmConfigured: () => push.fcmConfigured,
  sendFcmNotification: push.fcm,
}));
const { generateKeyPairSync } = await import('node:crypto');
process.env.APNS_KEY_CONTENT = Buffer.from(
  generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' })
).toString('base64');

const { forEachLimit, sendReminderDigests } = await import('../src/reminder-digest.js');

type Env = 'production' | 'sandbox' | null;
const device = (id: string, platform: string, apns_environment: Env = null) => ({
  id, token: `tok-${id}`, platform, apns_environment,
});
const claim = (user_id: string, devices: unknown[], overdue_count = 7) => ({
  user_id,
  overdue_count,
  top_items: [{ name: 'Filter', days: null }, { name: 'Oil', days: 40 }],
  devices,
});
const pages = (...list: unknown[][]) => {
  for (const data of [...list, []]) db.rpc.mockResolvedValueOnce({ data, error: null });
};
const refused = (reason: string, status = 400) => ({ sent: [], failed: [{ status, response: { reason } }] });

beforeEach(() => {
  vi.resetAllMocks();
  db.from.mockImplementation(() => ({
    delete: () => ({ eq: async (_c: string, id: string) => (db.calls.push({ op: 'delete', id }), { error: null }) }),
    update: (value: unknown) => ({
      eq: async (_c: string, id: string) => (db.calls.push({ op: 'update', value, id }), { error: null }),
    }),
  }));
  db.calls.length = 0;
  push.fcmConfigured = true;
  push.apns.mockResolvedValue({ sent: [{}], failed: [] });
  push.fcm.mockResolvedValue({ ok: true, unregistered: false });
  vi.spyOn(console, 'error').mockImplementation(() => {});
  vi.spyOn(console, 'log').mockImplementation(() => {});
});

describe('sendReminderDigests', () => {
  it('claims page after page and reaches more than 1,000 devices', async () => {
    const page = (p: number) =>
      Array.from({ length: 50 }, (_, u) =>
        claim(`u${p}-${u}`, Array.from({ length: 8 }, (_, d) => device(`${p}-${u}-${d}`, 'android')))
      );
    pages(page(1), page(2), page(3));

    await expect(sendReminderDigests()).resolves.toMatchObject({ users: 150, sent: 1200, errors: 0 });
    expect(new Set(push.fcm.mock.calls.map(([token]) => token)).size).toBe(1200);
  });

  it('routes by platform and sends the same words to both', async () => {
    pages([claim('u', [device('a', 'ios'), device('b', 'android')])]);
    await sendReminderDigests();

    const [notification, token] = push.apns.mock.calls[0];
    expect(token).toBe('tok-a');
    const { title, body } = push.fcm.mock.calls[0][1];
    expect(notification.aps.alert).toEqual({ title, body });
    expect(title).toBe('7 Overdue Items');
    expect(body).toBe('You have overdue items: Filter (never), Oil (40d)...');
  });

  it('fails the run on a database error, and sends nothing', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'connection refused' } });
    await expect(sendReminderDigests()).rejects.toThrow('connection refused');
    expect(push.apns).not.toHaveBeenCalled();
  });

  it('counts failed pushes and carries on', async () => {
    pages([claim('u', [device('a', 'android'), device('b', 'android')])]);
    push.fcm.mockResolvedValueOnce({ ok: false, unregistered: false, error: 'FCM send failed (500)' });
    await expect(sendReminderDigests()).resolves.toMatchObject({ sent: 1, errors: 1, pruned: 0 });
    expect(db.calls).toEqual([]);
  });

  it('skips Android quietly when FCM is not set up', async () => {
    push.fcmConfigured = false;
    pages([claim('u', [device('a', 'android')])]);
    await expect(sendReminderDigests()).resolves.toMatchObject({ skippedAndroid: 1, errors: 0 });
    expect(push.fcm).not.toHaveBeenCalled();
  });

  it('stops between pages when asked to', async () => {
    const stop = new AbortController();
    db.rpc.mockImplementation(async () => {
      stop.abort();
      return { data: [claim('u', [device('a', 'android')])], error: null };
    });
    await expect(sendReminderDigests(stop.signal)).resolves.toMatchObject({ users: 1, sent: 1 });
    expect(db.rpc).toHaveBeenCalledTimes(1);
  });
});

describe('dead APNs tokens', () => {
  it.each<[string, number, Env, boolean]>([
    ['BadDeviceToken', 400, null, false],
    ['BadDeviceToken', 400, 'sandbox', false],
    ['BadDeviceToken', 400, 'production', true],
    ['DeviceTokenNotForTopic', 400, null, false],
    ['DeviceTokenNotForTopic', 400, 'production', true],
    ['Unregistered', 410, null, true],
    ['InternalServerError', 500, 'production', false],
  ])('%s (%i) for a token last accepted by %s: deleted = %s', async (reason, status, env, deleted) => {
    pages([claim('u', [device('a', 'ios', env)])]);
    push.apns.mockResolvedValue(refused(reason, status));
    await expect(sendReminderDigests()).resolves.toMatchObject({ pruned: deleted ? 1 : 0, errors: 1 });
    expect(db.calls).toEqual(deleted ? [{ op: 'delete', id: 'a' }] : []);
  });

  it('remembers which environment accepted a token, once', async () => {
    pages([claim('u', [device('new', 'ios'), device('known', 'ios', 'production')])]);
    await sendReminderDigests();
    expect(db.calls).toEqual([{ op: 'update', id: 'new', value: { apns_environment: 'production' } }]);
  });
});

describe('forEachLimit', () => {
  it('handles every item with no more than the limit at once', async () => {
    let active = 0;
    let peak = 0;
    const seen: number[] = [];
    await forEachLimit(Array.from({ length: 100 }, (_, i) => i), 7, async (i) => {
      peak = Math.max(peak, ++active);
      await new Promise((resolve) => setImmediate(resolve));
      active--;
      seen.push(i);
    });
    expect(peak).toBe(7);
    expect(seen.sort((a, b) => a - b)).toEqual(Array.from({ length: 100 }, (_, i) => i));
  });
});
