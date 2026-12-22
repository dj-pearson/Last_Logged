import { Hono } from "hono";
import { logError } from "./logger.js";
import {
  rateLimit,
  corsMiddleware,
  bodyLimit,
  requestLogger,
} from "./middleware.js";
import { reminderDigest } from "./reminder-digest.js";
import { revenuecatWebhook } from "./revenuecat-webhook.js";
import { exportData } from "./export-data.js";
import { cleanup } from "./cleanup.js";
import { deleteAccount } from "./delete-account.js";
import { authRateLimit } from "./auth-rate-limit.js";
import { captureError } from "./crash-reporting.js";
import { supabase } from "./supabase.js";

// Surfaced by /health so a deploy can be identified without shell access.
const APP_VERSION = process.env.APP_VERSION ?? "dev";

/**
 * Builds the complete HTTP app: every middleware and every route, in the order
 * production uses. It starts no server and schedules no jobs, so tests drive
 * exactly what is deployed.
 */
export function createApp(): Hono {
  const app = new Hono();

  // Any exception a route does not handle lands here. Without this Hono returns
  // a bare 500 and the failure is invisible.
  app.onError((err, c) => {
    captureError(err, `${c.req.method} ${new URL(c.req.url).pathname}`);
    return c.json({ error: "Internal server error" }, 500);
  });

  // ---- Global Middleware ----
  app.use("*", requestLogger);
  app.use("*", corsMiddleware);
  app.use("*", bodyLimit(1_048_576)); // 1 MB max body

  // ---- Rate Limits (per-route) ----
  // Webhook: generous limit for RevenueCat retries
  app.use(
    "/webhooks/*",
    rateLimit({ windowMs: 60_000, max: 60, keyPrefix: "webhook" })
  );
  // Export: stricter — authenticated, expensive query
  app.use(
    "/export-data",
    rateLimit({ windowMs: 60_000, max: 10, keyPrefix: "export" })
  );
  // Digest/cleanup trigger: very strict — only cron/admin
  app.use(
    "/send-reminder-digest",
    rateLimit({ windowMs: 60_000, max: 2, keyPrefix: "digest" })
  );
  app.use(
    "/cleanup-old-data",
    rateLimit({ windowMs: 60_000, max: 2, keyPrefix: "cleanup" })
  );
  // Default for everything else
  app.use(
    "*",
    rateLimit({ windowMs: 15 * 60_000, max: 100, keyPrefix: "global" })
  );

  // Health check. Verifies Supabase connectivity rather than always reporting
  // "ok" — a static 200 tells a load balancer nothing and kept a broken instance
  // in rotation.
  const startedAt = Date.now();

  app.get("/health", async (c) => {
    const checks: Record<string, string> = {};
    let healthy = true;

    try {
      const { error } = await supabase
        .from("users")
        .select("id", { count: "exact", head: true })
        .limit(1);

      if (error) throw new Error(error.message);
      checks.database = "ok";
    } catch (err) {
      healthy = false;
      checks.database = err instanceof Error ? err.message : String(err);
      logError("health_check_failed", err);
    }

    const body = {
      status: healthy ? "ok" : "degraded",
      version: APP_VERSION,
      uptimeSeconds: Math.floor((Date.now() - startedAt) / 1000),
      checks,
    };

    return c.json(body, healthy ? 200 : 503);
  });

  // Liveness only — for platforms that need a probe which never touches the DB.
  app.get("/health/live", (c) => c.json({ status: "ok" }));

  // Reminder digest. The route itself carries cronAuth(); see the note in
  // middleware.ts for why it must not be attached here.
  app.route("/", reminderDigest);

  // RevenueCat subscription webhook
  app.route("/", revenuecatWebhook);

  // Data export
  app.route("/", exportData);

  // Auth rate limiting
  app.use(
    "/auth/*",
    rateLimit({ windowMs: 60_000, max: 30, keyPrefix: "auth" })
  );
  app.route("/", authRateLimit);

  // Account deletion
  app.use(
    "/delete-account",
    rateLimit({ windowMs: 60_000, max: 3, keyPrefix: "delete-account" })
  );
  app.route("/", deleteAccount);

  // Data cleanup (cronAuth() is on the route)
  app.route("/", cleanup);

  return app;
}
