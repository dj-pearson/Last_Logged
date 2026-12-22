import { describe, it, expect, beforeEach, vi } from 'vitest';
import { strFromU8, unzipSync } from 'fflate';
import { csvCell, toCsv } from '../src/export-csv.js';

process.env.RATE_LIMIT_STORE = 'memory';
const AUTH_ID = '4bedb450-8ef2-41e9-b475-0800200c9a66';

const db = vi.hoisted(() => ({ auth: { getUser: vi.fn() }, from: vi.fn(), rpc: vi.fn() }));
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { createApp } = await import('../src/app.js');
const app = createApp();

let nextIp = 0;
const request = (query = '') =>
  app.request(`/export-data${query}`, {
    method: 'POST',
    headers: { Authorization: 'Bearer token', 'x-forwarded-for': `10.4.0.${++nextIp}` },
  });

const DOCUMENT = {
  schemaVersion: 1,
  exportedAt: '2026-12-22T10:00:00.000Z',
  platform: 'server',
  profile: { id: 'u', email: 'a@example.test', displayName: '=HYPERLINK("http://x")', reminderHour: 9 },
  categories: [{ id: 'c', name: 'Home', sortOrder: -1, isDefault: true }],
  trackerItems: [{ id: 't', name: 'Filter, "big"', reminderIntervalDays: null }],
  completionLogs: Array.from({ length: 2500 }, (_, n) => ({ id: `l${n}`, trackerItemId: 't', notes: `line\r${n}` })),
  devices: [],
  purchases: [],
  activity: [{ action: 'subscription_tier_changed', details: { from: 'free', to: 'premium' } }],
};

/** A strict RFC 4180 reader, so the test does not trust the writer's rules. */
function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let i = 0;
  while (i < text.length) {
    let cell = '';
    if (text[i] === '"') {
      for (i++; !(text[i] === '"' && text[i + 1] !== '"'); i++) {
        if (i >= text.length) throw new Error('unterminated quote');
        if (text[i] === '"') i++;
        cell += text[i];
      }
      i++;
    } else {
      while (i < text.length && text[i] !== ',' && text[i] !== '\r') cell += text[i++];
    }
    row.push(cell);
    if (text[i] === ',') i++;
    else if (text.startsWith('\r\n', i)) {
      rows.push(row);
      row = [];
      i += 2;
    } else throw new Error(`unexpected ${JSON.stringify(text[i])} at ${i}`);
  }
  return rows;
}

describe('POST /export-data', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.spyOn(console, 'error').mockImplementation(() => {});
    db.auth.getUser.mockResolvedValue({ data: { user: { id: AUTH_ID } }, error: null });
    db.rpc.mockResolvedValue({ data: DOCUMENT, error: null });
  });

  it('returns the whole document for the caller as JSON', async () => {
    const res = await request();
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    await expect(res.json()).resolves.toEqual(DOCUMENT);
    expect(db.rpc.mock.calls).toEqual([['export_user_data', { p_auth_id: AUTH_ID }]]);
  });

  it.each([
    ['the query fails', { data: null, error: { message: 'canceling statement due to statement timeout' } }],
    ['there is no profile', { data: null, error: null }],
  ])('answers 500 when %s', async (_label, result) => {
    db.rpc.mockResolvedValue(result);
    const res = await request();
    expect(res.status).toBe(500);
    expect(await res.text()).not.toContain('statement');
  });

  it('refuses an unknown format before reading anything', async () => {
    expect((await request('?format=xml')).status).toBe(400);
    expect(db.rpc).not.toHaveBeenCalled();
  });

  it('returns one parseable CSV file per table in a zip', async () => {
    const res = await request('?format=csv');
    expect(res.headers.get('Content-Type')).toBe('application/zip');
    expect(res.headers.get('Content-Disposition')).toContain('lastlogged-export-2026-12-22.zip');

    const files = unzipSync(new Uint8Array(await res.arrayBuffer()));
    expect(Object.keys(files)).toEqual([
      'profile.csv', 'categories.csv', 'trackerItems.csv', 'completionLogs.csv',
      'devices.csv', 'purchases.csv', 'activity.csv',
    ]);
    const table = (name: string) => {
      expect([...files[name].slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]); // UTF-8 byte order mark
      return parseCsv(strFromU8(files[name].slice(3)));
    };
    expect(table('completionLogs.csv')).toHaveLength(2501);
    expect(table('completionLogs.csv')[1]).toEqual(['l0', 't', '', 'line\r0']);
    expect(table('trackerItems.csv')[1][1]).toBe('Filter, "big"');
    expect(table('profile.csv')[1][2]).toBe('\'=HYPERLINK("http://x")');
    expect(table('categories.csv')[1][4]).toBe('-1');
    expect(table('devices.csv')).toEqual([['id', 'platform', 'deviceName', 'pushToken', 'lastSeenAt', 'createdAt']]);
    expect(table('activity.csv')[1][3]).toBe('{"from":"free","to":"premium"}');
  });
});

describe('csvCell', () => {
  it.each([
    ['plain', 'plain'],
    ['a,b', '"a,b"'],
    ['say "hi"', '"say ""hi"""'],
    ['line\nbreak', '"line\nbreak"'],
    ['line\rbreak', '"line\rbreak"'],
    ['=1+1', "'=1+1"],
    ['+1', "'+1"],
    ['-1', "'-1"],
    ['@SUM(A1)', "'@SUM(A1)"],
    ['\t=1', "'\t=1"],
    ['=A1,B1', '"\'=A1,B1"'],
    [-1, '-1'],
    [false, 'false'],
    [null, ''],
    [undefined, ''],
  ])('%j becomes %j', (value, expected) => expect(csvCell(value)).toBe(expected));

  it('writes a header for an empty table', () => expect(toCsv(['a', 'b'], [])).toBe('a,b\r\n'));
});
