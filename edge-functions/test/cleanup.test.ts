import { describe, it, expect, beforeEach, vi } from 'vitest';

const db = vi.hoisted(() => {
  const query: Record<string, unknown> = {};
  for (const method of ['select', 'delete', 'eq', 'gte', 'lt']) query[method] = () => query;
  query.then = (resolve: (value: unknown) => unknown) => resolve({ data: [], count: 0, error: null });
  return { from: vi.fn(() => query), rpc: vi.fn() };
});
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { runCleanup } = await import('../src/cleanup.js');

const purgeCalls = () => db.rpc.mock.calls.filter(([name]) => name === 'purge_tombstones');

describe('tombstone purge', () => {
  beforeEach(() => db.rpc.mockReset());

  it('keeps going until no table fills a batch, and adds the counts up', async () => {
    const batches = [
      { logs: 1000, trackers: 3, categories: 0 },
      { logs: 0, trackers: 1000, categories: 1 },
      { logs: 0, trackers: 2, categories: 0 },
    ];
    db.rpc.mockImplementation((name: string) =>
      Promise.resolve({ data: name === 'purge_tombstones' ? [batches.shift()] : 4, error: null })
    );

    await expect(runCleanup()).resolves.toMatchObject({
      purgedLogs: 1000,
      purgedTrackers: 1005,
      purgedCategories: 1,
      prunedRateLimits: 4,
    });
    expect(purgeCalls()).toHaveLength(3);
    expect(purgeCalls()[0][1]).toEqual({ p_retention_days: 90, p_batch: 1000 });
  });

  it('fails the job when the purge fails', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'connection lost' } });
    await expect(runCleanup()).rejects.toThrow('connection lost');
  });
});
