import { describe, it, expect, vi } from 'vitest';

const db = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../src/supabase.js', () => ({ supabase: db }));
const { replayBillingEvents } = await import('../src/billing-replay.js');

describe('billing replay', () => {
  it('reports how many events it applied', async () => {
    db.rpc.mockResolvedValue({ data: 3, error: null });
    await expect(replayBillingEvents()).resolves.toEqual({ applied: 3 });
    expect(db.rpc.mock.calls).toEqual([['replay_unmatched_billing_events']]);
  });

  it('rejects when the database fails, so the job is reported', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'connection lost' } });
    await expect(replayBillingEvents()).rejects.toThrow('connection lost');
  });
});
