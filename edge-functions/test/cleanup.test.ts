import { describe, it, expect, beforeEach, vi } from 'vitest';

const db = vi.hoisted(() => {
  const query: Record<string, unknown> = {};
  for (const method of ['select', 'delete', 'eq', 'gte', 'lt']) query[method] = () => query;
  query.then = (resolve: (value: unknown) => unknown) => resolve({ data: [], count: 0, error: null });
  return { from: vi.fn(() => query), rpc: vi.fn() };
});
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { runCleanup } = await import('../src/cleanup.js');

const calls = (name: string) => db.rpc.mock.calls.filter(([called]) => called === name);
const NOTHING = { rate_limits: 0, auth_rate_limits: 0, devices: 0, digests: 0, billing_events: 0 };

describe('cleanup', () => {
  beforeEach(() => {
    db.rpc.mockReset();
    db.from.mockClear();
  });

  it('keeps going until no table fills a batch, and adds the counts up', async () => {
    const tombstones = [
      { logs: 1000, trackers: 3, categories: 0 },
      { logs: 0, trackers: 1000, categories: 1 },
      { logs: 0, trackers: 2, categories: 0 },
    ];
    const operational = [{ ...NOTHING, rate_limits: 1000 }, { ...NOTHING, rate_limits: 4, devices: 2 }];
    db.rpc.mockImplementation((name: string) =>
      Promise.resolve({
        data: [name === 'purge_tombstones' ? tombstones.shift() : operational.shift()],
        error: null,
      })
    );

    await expect(runCleanup()).resolves.toEqual({
      tombstones: { logs: 1000, trackers: 1005, categories: 1 },
      operational: { ...NOTHING, rate_limits: 1004, devices: 2 },
    });
    expect(calls('purge_tombstones')).toHaveLength(3);
    expect(calls('purge_tombstones')[0][1]).toEqual({ p_retention_days: 90, p_batch: 1000 });
    expect(calls('purge_operational_rows')).toHaveLength(2);
  });

  it('touches tables only through the two purge functions, so archived trackers are safe', async () => {
    db.rpc.mockImplementation((name: string) =>
      Promise.resolve({
        data: [name === 'purge_tombstones' ? { logs: 0, trackers: 0, categories: 0 } : NOTHING],
        error: null,
      })
    );
    await runCleanup();
    expect(db.from).not.toHaveBeenCalled();
    expect(new Set(db.rpc.mock.calls.map(([name]) => name))).toEqual(
      new Set(['purge_tombstones', 'purge_operational_rows'])
    );
  });

  it.each(['purge_tombstones', 'purge_operational_rows'])('fails the job when %s fails', async (failing) => {
    db.rpc.mockImplementation((name: string) =>
      Promise.resolve(
        name === failing
          ? { data: null, error: { message: 'connection lost' } }
          : { data: [{ logs: 0 }], error: null }
      )
    );
    await expect(runCleanup()).rejects.toThrow('connection lost');
  });
});
