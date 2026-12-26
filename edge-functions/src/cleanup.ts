import { Hono } from "hono";
import { supabase } from "./supabase.js";
import { cronAuth } from "./middleware.js";
import { log } from "./logger.js";
import { captureError } from "./crash-reporting.js";

export const cleanup = new Hono();

// Tombstones must outlive a device's longest time offline: once one is purged, a
// device that never pulled it keeps showing the deleted row.
const TOMBSTONE_RETENTION_DAYS = 90;
const BATCH = 1000;

/**
 * Calls a purge function until no table fills a batch, and adds the counts up.
 * Short transactions, so nobody waits long for a lock.
 */
async function purge(name: string, args: Record<string, number>): Promise<Record<string, number>> {
  const total: Record<string, number> = {};
  for (;;) {
    const { data, error } = await supabase.rpc(name, { ...args, p_batch: BATCH });
    if (error) throw new Error(`${name}: ${error.message}`);

    const batch = (Array.isArray(data) ? data[0] : data) as Record<string, number> | undefined;
    if (!batch) throw new Error(`${name} returned no row`);

    for (const [table, count] of Object.entries(batch)) total[table] = (total[table] ?? 0) + count;
    if (Math.max(...Object.values(batch)) < BATCH) return total;
  }
}

/**
 * Removes deleted rows past retention and expired operational rows. The periods
 * for the latter are in purge_operational_rows(). Archived trackers are never
 * removed: only their owner deletes them.
 *
 * Any failure rejects, so the job and the endpoint both report it.
 */
export async function runCleanup() {
  const tombstones = await purge("purge_tombstones", { p_retention_days: TOMBSTONE_RETENTION_DAYS });
  const operational = await purge("purge_operational_rows", {});
  return { tombstones, operational };
}

cleanup.post("/cleanup-old-data", cronAuth(), async (c) => {
  try {
    const stats = await runCleanup();
    log("cleanup_complete", stats, c);
    return c.json({ success: true, stats });
  } catch (err) {
    captureError(err, "cleanup");
    return c.json({ error: "Cleanup failed" }, 500);
  }
});
