import { Hono } from "hono";
import { supabase } from "./supabase.js";
import { cronAuth } from "./middleware.js";
import { log, logError } from "./logger.js";

export const cleanup = new Hono();

// Retention periods
// Tombstones must outlive a device's longest time offline: once one is purged, a
// device that never pulled it keeps showing the deleted row.
const TOMBSTONE_RETENTION_DAYS = 90;
const TOMBSTONE_BATCH = 1000;
const ARCHIVED_ITEM_RETENTION_DAYS = 180;

interface PurgeCounts {
  logs: number;
  trackers: number;
  categories: number;
}

/** Purges in batches so no single transaction holds locks for long. */
async function purgeTombstones(): Promise<PurgeCounts> {
  const total: PurgeCounts = { logs: 0, trackers: 0, categories: 0 };

  for (;;) {
    const { data, error } = await supabase.rpc("purge_tombstones", {
      p_retention_days: TOMBSTONE_RETENTION_DAYS,
      p_batch: TOMBSTONE_BATCH,
    });
    if (error) throw new Error(`purge_tombstones: ${error.message}`);

    const batch = (Array.isArray(data) ? data[0] : data) as PurgeCounts | undefined;
    if (!batch) throw new Error("purge_tombstones returned no row");

    total.logs += batch.logs;
    total.trackers += batch.trackers;
    total.categories += batch.categories;
    if (Math.max(batch.logs, batch.trackers, batch.categories) < TOMBSTONE_BATCH) return total;
  }
}

export async function runCleanup(): Promise<{
  purgedLogs: number;
  purgedTrackers: number;
  purgedCategories: number;
  deletedArchivedItems: number;
  prunedRateLimits: number;
}> {
  const stats = {
    purgedLogs: 0,
    purgedTrackers: 0,
    purgedCategories: 0,
    deletedArchivedItems: 0,
    prunedRateLimits: 0,
  };

  // 1. Purge tombstones past retention. A failure fails the job: the callers
  // log it and the endpoint answers 500.
  const purged = await purgeTombstones();
  stats.purgedLogs = purged.logs;
  stats.purgedTrackers = purged.trackers;
  stats.purgedCategories = purged.categories;

  // 2. Permanently delete archived tracker_items with no recent completion_logs
  const archivedCutoff = new Date();
  archivedCutoff.setDate(archivedCutoff.getDate() - ARCHIVED_ITEM_RETENTION_DAYS);

  // Find archived items with no completion logs newer than the cutoff
  const { data: archivedItems, error: archivedError } = await supabase
    .from("tracker_items")
    .select("id")
    .eq("is_archived", true)
    .lt("updated_at", archivedCutoff.toISOString());

  if (archivedError) {
    logError("cleanup_fetch_archived_items_failed", archivedError.message);
  } else if (archivedItems && archivedItems.length > 0) {
    // For each archived item, check if it has recent completion logs
    for (const item of archivedItems) {
      const { count } = await supabase
        .from("completion_logs")
        .select("id", { count: "exact", head: true })
        .eq("tracker_item_id", item.id)
        .gte("completed_at", archivedCutoff.toISOString());

      if (count === 0) {
        // No recent logs — safe to delete
        const { error: deleteError } = await supabase
          .from("tracker_items")
          .delete()
          .eq("id", item.id);

        if (deleteError) {
          logError("cleanup_delete_archived_item_failed", deleteError.message, { itemId: item.id });
        } else {
          stats.deletedArchivedItems++;
        }
      }
    }
  }

  // 3. Prune expired shared rate-limit buckets so the table stays bounded.
  const { data: prunedCount, error: pruneError } = await supabase.rpc("prune_rate_limits");

  if (pruneError) {
    logError("cleanup_prune_rate_limits_failed", pruneError.message);
  } else {
    stats.prunedRateLimits = Number(prunedCount ?? 0);
  }

  return stats;
}

cleanup.post("/cleanup-old-data", cronAuth(), async (c) => {
  log("cleanup_start", {}, c);
  try {
    const stats = await runCleanup();
    log("cleanup_complete", stats, c);
    return c.json({ success: true, stats });
  } catch (err) {
    logError("cleanup_error", err, {}, c);
    return c.json({ error: "Cleanup failed" }, 500);
  }
});
