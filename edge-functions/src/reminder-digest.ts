import { Hono } from "hono";
import { supabase } from "./supabase.js";
import { cronAuth } from "./middleware.js";
import { log, logError } from "./logger.js";
import { captureError } from "./crash-reporting.js";
import { stopping } from "./lifecycle.js";
import { ApnsEnvironment, apnsEnvironment, buildDigestNotification, sendApnsNotification } from "./apns.js";
import { buildDigestPayload, isFcmConfigured, PushResult, sendFcmNotification } from "./fcm.js";
import type { OverdueItem } from "./digest-message.js";

export const reminderDigest = new Hono();

/** Users per claim. Small, because a crash costs a claimed user that day's digest. */
const PAGE_SIZE = 50;
const SEND_CONCURRENCY = 20;

interface Device {
  id: string;
  token: string;
  platform: "ios" | "android";
  apns_environment: ApnsEnvironment | null;
}

interface ClaimedDigest {
  user_id: string;
  overdue_count: number;
  top_items: { name: string; days: number | null }[];
  devices: Device[];
}

/** Runs `work` over `items`, at most `limit` at a time. */
export async function forEachLimit<T>(
  items: T[],
  limit: number,
  work: (item: T) => Promise<void>
): Promise<void> {
  const queue = items.values();
  await Promise.all(
    Array.from({ length: Math.min(limit, items.length) }, async () => {
      for (const item of queue) await work(item);
    })
  );
}

/**
 * Sends the digest to everyone whose reminder hour it is. Who that is, what is
 * overdue and the once-a-day rule all live in claim_reminder_digests(), so
 * running this twice, or on two instances, sends nothing twice.
 *
 * A database error rejects. A push that fails is counted and the run goes on.
 * Aborting `signal` stops it after the current page.
 */
export async function sendReminderDigests(signal?: AbortSignal) {
  const stats = { users: 0, sent: 0, errors: 0, pruned: 0, skippedAndroid: 0 };
  const fcmConfigured = isFcmConfigured();

  while (!signal?.aborted) {
    const { data, error } = await supabase.rpc("claim_reminder_digests", { p_limit: PAGE_SIZE });
    if (error) throw new Error(`claim_reminder_digests: ${error.message}`);
    const page = (data ?? []) as ClaimedDigest[];
    if (page.length === 0) break;
    stats.users += page.length;

    const sends = page.flatMap((digest) => digest.devices.map((device) => ({ digest, device })));
    await forEachLimit(sends, SEND_CONCURRENCY, async ({ digest, device }) => {
      if (device.platform === "android" && !fcmConfigured) {
        stats.skippedAndroid++;
        return;
      }
      const context = { userId: digest.user_id, deviceId: device.id, platform: device.platform };
      const result = await send(digest, device);
      if (result.ok) {
        stats.sent++;
        await rememberApnsEnvironment(device);
        return;
      }
      stats.errors++;
      logError("digest_send_failed", result.error, context);
      if (result.unregistered && (await pruneDevice(device.id))) {
        stats.pruned++;
        log("digest_pruned_dead_device", context);
      }
    });
  }

  return stats;
}

function send(digest: ClaimedDigest, device: Device): Promise<PushResult> {
  const items: OverdueItem[] = digest.top_items.map((i) => ({ name: i.name, daysSinceCompletion: i.days }));
  return device.platform === "ios"
    ? sendApnsNotification(
        device.token,
        buildDigestNotification(items, digest.overdue_count),
        device.apns_environment
      )
    : sendFcmNotification(device.token, buildDigestPayload(items, digest.overdue_count));
}

// A failure of either write below costs one wasted push tomorrow, not the run.
async function rememberApnsEnvironment(device: Device): Promise<void> {
  if (device.platform !== "ios" || device.apns_environment === apnsEnvironment()) return;
  const { error } = await supabase
    .from("user_devices")
    .update({ apns_environment: apnsEnvironment() })
    .eq("id", device.id);
  if (error) logError("digest_device_update_failed", error.message, { deviceId: device.id });
}

async function pruneDevice(deviceId: string): Promise<boolean> {
  const { error } = await supabase.from("user_devices").delete().eq("id", deviceId);
  if (error) logError("digest_prune_device_failed", error.message, { deviceId });
  return !error;
}

reminderDigest.post("/send-reminder-digest", cronAuth(), async (c) => {
  try {
    const stats = await sendReminderDigests(stopping.signal);
    log("digest_complete", stats, c);
    return c.json({ success: true, stats });
  } catch (err) {
    captureError(err, "reminder_digest");
    return c.json({ error: "Digest failed" }, 500);
  }
});
