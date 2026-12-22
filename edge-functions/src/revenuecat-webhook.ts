import crypto from "node:crypto";
import { Hono } from "hono";
import { supabase } from "./supabase.js";
import { log, logError, logWarn } from "./logger.js";
import { secureCompare } from "./secure-compare.js";
import { interpretEvent, RevenueCatEvent } from "./revenuecat-events.js";

export const revenuecatWebhook = new Hono();

const SIGNATURE_TOLERANCE_SECONDS = 5 * 60;

/**
 * Verifies `X-RevenueCat-Webhook-Signature: t=<unix seconds>,v1=<hex hmac>`,
 * an HMAC-SHA256 over "<t>.<raw body>". It must see the bytes as received:
 * re-serialized JSON hashes differently. RevenueCat signs every retry afresh,
 * so the tolerance does not have to cover its 80-minute retry window.
 */
export function verifyWebhookSignature(
  body: Uint8Array,
  header: string,
  secret: string,
  nowMs: number = Date.now()
): boolean {
  let timestamp = "";
  let signature = "";
  for (const part of header.split(",")) {
    const separator = part.indexOf("=");
    const key = part.slice(0, separator).trim();
    if (key === "t") timestamp = part.slice(separator + 1).trim();
    if (key === "v1") signature = part.slice(separator + 1).trim();
  }
  if (!/^\d+$/.test(timestamp) || signature === "") return false;

  const expected = crypto
    .createHmac("sha256", secret)
    .update(`${timestamp}.`)
    .update(body)
    .digest("hex");
  if (!secureCompare(signature.toLowerCase(), expected)) return false;

  return Math.abs(nowMs / 1000 - Number(timestamp)) <= SIGNATURE_TOLERANCE_SECONDS;
}

interface BillingResult {
  outcome: "applied" | "stale" | "duplicate" | "unknown_user";
  tier?: string | null;
  replayed?: number;
}

revenuecatWebhook.post("/webhooks/revenuecat", async (c) => {
  // The header value set on the webhook in the RevenueCat dashboard, compared
  // whole. validate-env.ts refuses to start the server without it.
  const expectedAuth = process.env.REVENUECAT_WEBHOOK_AUTH;
  if (!expectedAuth) {
    logError("webhook_not_configured", "REVENUECAT_WEBHOOK_AUTH is not set", {}, c);
    return c.json({ error: "Webhook not configured" }, 503);
  }
  if (!secureCompare(c.req.header("Authorization") ?? "", expectedAuth)) {
    logWarn("webhook_auth_failed", { reason: "authorization_header" }, c);
    return c.json({ error: "Unauthorized" }, 401);
  }

  const rawBody = new Uint8Array(await c.req.arrayBuffer());

  const signingSecret = process.env.REVENUECAT_WEBHOOK_SIGNING_SECRET;
  if (signingSecret) {
    const header = c.req.header("X-RevenueCat-Webhook-Signature") ?? "";
    if (!verifyWebhookSignature(rawBody, header, signingSecret)) {
      logWarn("webhook_auth_failed", { reason: "signature" }, c);
      return c.json({ error: "Unauthorized" }, 401);
    }
  }

  let event: RevenueCatEvent | null | undefined;
  try {
    const payload = JSON.parse(new TextDecoder().decode(rawBody)) as {
      event?: RevenueCatEvent | null;
    } | null;
    event = payload?.event;
  } catch {
    return c.json({ error: "Invalid JSON body" }, 400);
  }
  if (!event || typeof event !== "object") {
    return c.json({ error: "Missing event" }, 400);
  }

  const allowSandbox = process.env.REVENUECAT_ALLOW_SANDBOX === "true";
  const meaning = interpretEvent(event, allowSandbox);
  const context = { eventId: event.id, eventType: event.type, environment: event.environment };

  if (meaning.kind === "invalid") {
    logError("webhook_event_invalid", meaning.reason, context, c);
    return c.json({ error: `Invalid event: ${meaning.reason}` }, 400);
  }
  if (meaning.kind === "ignore") {
    // A paid product outside the entitlement means the dashboard is set up wrong.
    const record = meaning.reason === "not_premium_entitlement" ? logWarn : log;
    record("webhook_event_ignored", { ...context, reason: meaning.reason, productId: event.product_id }, c);
    return c.json({ success: true, outcome: "ignored", reason: meaning.reason });
  }

  const { data, error } = await supabase.rpc("apply_billing_event", {
    p_request: meaning.request,
  });
  if (error || !data) {
    // Non-2xx makes RevenueCat retry, which is safe: events apply once.
    logError("webhook_apply_failed", error?.message ?? "empty result", context, c);
    return c.json({ error: "Failed to apply event" }, 500);
  }

  const result = data as BillingResult;
  if (result.outcome === "unknown_user") {
    // Kept in billing_events. A retry would not help: the usual cause is a
    // purchase made before signing in, and the event that links the anonymous
    // id to the account applies this one too.
    logWarn("webhook_user_unknown", context, c);
  } else {
    log("webhook_event_processed", { ...context, ...result }, c);
  }
  return c.json({ success: true, ...result });
});
