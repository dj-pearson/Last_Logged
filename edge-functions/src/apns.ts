import crypto from "node:crypto";
import { readFileSync } from "node:fs";
import apn from "@parse/node-apn";
import type { PushResult } from "./fcm.js";
import { DIGEST_TTL_SECONDS, digestMessage, OverdueItem } from "./digest-message.js";

export type ApnsEnvironment = "production" | "sandbox";

export function apnsEnvironment(): ApnsEnvironment {
  return process.env.APNS_PRODUCTION === "true" ? "production" : "sandbox";
}

/**
 * The .p8 key: base64 (or the PEM text itself) in APNS_KEY_CONTENT, else the
 * file at APNS_KEY_PATH. Throws when it is missing or is not a private key, so
 * that startup fails instead of the first digest.
 */
export function loadApnsKey(): string {
  const content = process.env.APNS_KEY_CONTENT;
  const pem = content
    ? content.includes("BEGIN")
      ? content.replace(/\\n/g, "\n")
      : Buffer.from(content, "base64").toString("utf8")
    : readFileSync(process.env.APNS_KEY_PATH || "./certs/AuthKey.p8", "utf8");
  const { asymmetricKeyType } = crypto.createPrivateKey(pem);
  if (asymmetricKeyType !== "ec") throw new Error(`expected an EC key, got ${asymmetricKeyType}`);
  return pem;
}

let provider: apn.Provider | null = null;

export function getApnProvider(): apn.Provider {
  provider ??= new apn.Provider({
    token: {
      key: loadApnsKey(),
      keyId: process.env.APNS_KEY_ID!,
      teamId: process.env.APNS_TEAM_ID!,
    },
    production: apnsEnvironment() === "production",
    requestTimeout: 10_000,
  });
  return provider;
}

export async function closeApns(): Promise<void> {
  await provider?.shutdown();
  provider = null;
}

export function buildDigestNotification(items: OverdueItem[], total = items.length): apn.Notification {
  const notification = new apn.Notification();
  notification.topic = process.env.APNS_BUNDLE_ID || "com.pearsonmedia.lastlogged";
  notification.pushType = "alert";
  notification.sound = "default";
  notification.expiry = Math.floor(Date.now() / 1000) + DIGEST_TTL_SECONDS;
  notification.alert = digestMessage(items, total);
  notification.payload = { type: "reminder_digest" };
  return notification;
}

/**
 * APNs says BadDeviceToken for a token from the other environment, and
 * DeviceTokenNotForTopic when APNS_BUNDLE_ID is wrong. One bad setting would
 * then delete every iPhone, so these count as dead only for a token that this
 * environment has accepted before. `Unregistered` is unambiguous.
 */
const AMBIGUOUS_REASONS = new Set(["BadDeviceToken", "DeviceTokenNotForTopic"]);

/** Sends one notification; the result has the same shape as sendFcmNotification's. */
export async function sendApnsNotification(
  deviceToken: string,
  notification: apn.Notification,
  lastAcceptedBy: ApnsEnvironment | null = null
): Promise<PushResult> {
  try {
    const result = await getApnProvider().send(notification, deviceToken);
    if (result.failed.length === 0) return { ok: true, unregistered: false };

    const failure = result.failed[0];
    const reason = failure.response?.reason ?? failure.error?.message ?? "unknown";
    const status = Number(failure.status ?? 0);
    return {
      ok: false,
      unregistered:
        status === 410 ||
        reason === "Unregistered" ||
        (AMBIGUOUS_REASONS.has(reason) && lastAcceptedBy === apnsEnvironment()),
      error: `APNs send failed (${status || "?"}): ${reason}`,
    };
  } catch (err) {
    return { ok: false, unregistered: false, error: err instanceof Error ? err.message : String(err) };
  }
}
