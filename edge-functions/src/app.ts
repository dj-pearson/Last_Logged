import { Hono, MiddlewareHandler } from "hono";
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
import { secureCompare } from "./secure-compare.js";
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

  app.use("*", requestLogger);
  app.use("*", corsMiddleware);

  // Before the rate limits: a probe that gets a 429 takes a healthy container
  // out of service.
  // Liveness never touches the database.
  app.get("/health/live", (c) => c.json({ status: "ok" }));
  app.get("/health", async (c) => {
    const database = await checkDatabase();
    return c.json(
      { status: database === "ok" ? "ok" : "degraded", version: APP_VERSION, checks: { database } },
      database === "ok" ? 200 : 503
    );
  });

  app.use("*", rateLimits());
  app.use("*", bodyLimit(1_048_576)); // 1 MB

  // Reminder digest. The route itself carries cronAuth(); see the note in
  // middleware.ts for why it must not be attached here.
  app.route("/", reminderDigest);

  // RevenueCat subscription webhook
  app.route("/", revenuecatWebhook);

  // Data export
  app.route("/", exportData);

  // Sign-in attempt counter for the apps
  app.route("/", authRateLimit);

  // Account deletion
  app.route("/", deleteAccount);

  // Data cleanup (cronAuth() is on the route)
  app.route("/", cleanup);

  return app;
}

/**
 * One limit per request. A path listed here is counted under its own limit and
 * everything else, unknown paths included, under the global one.
 */
function rateLimits(): MiddlewareHandler {
  const minute = 60_000;
  const byPath: Record<string, MiddlewareHandler> = {
    // Only callers without the right header are limited. All of RevenueCat's
    // deliveries come from a few addresses, and after a handful of refusals it
    // gives an event up for good.
    "/webhooks/revenuecat": rateLimit({
      windowMs: minute,
      max: 60,
      keyPrefix: "webhook",
      skip: (c) =>
        Boolean(process.env.REVENUECAT_WEBHOOK_AUTH) &&
        secureCompare(c.req.header("Authorization") ?? "", process.env.REVENUECAT_WEBHOOK_AUTH!),
    }),
    "/export-data": rateLimit({ windowMs: minute, max: 10, keyPrefix: "export" }),
    "/delete-account": rateLimit({ windowMs: minute, max: 3, keyPrefix: "delete-account" }),
    "/send-reminder-digest": rateLimit({ windowMs: minute, max: 2, keyPrefix: "digest" }),
    "/cleanup-old-data": rateLimit({ windowMs: minute, max: 2, keyPrefix: "cleanup" }),
    // Does its own counting.
    "/auth/check-rate-limit": (_c, next) => next(),
  };
  const everythingElse = rateLimit({ windowMs: 15 * minute, max: 100, keyPrefix: "global" });

  return (c, next) =>
    (Object.hasOwn(byPath, c.req.path) ? byPath[c.req.path] : everythingElse)(c, next);
}

const HEALTH_CACHE_MS = 5_000;
let lastCheck: { at: number; result: Promise<"ok" | "unavailable"> } | undefined;

/**
 * The route is public and unlimited, so the answer is shared for a few seconds,
 * and it never says why: that goes to the log.
 */
function checkDatabase(): Promise<"ok" | "unavailable"> {
  if (!lastCheck || Date.now() - lastCheck.at >= HEALTH_CACHE_MS) {
    lastCheck = { at: Date.now(), result: queryDatabase() };
  }
  return lastCheck.result;
}

async function queryDatabase(): Promise<"ok" | "unavailable"> {
  try {
    const { error } = await supabase
      .from("users")
      .select("id")
      .limit(1)
      .abortSignal(AbortSignal.timeout(5_000));
    if (error) throw new Error(error.message);
    return "ok";
  } catch (err) {
    logError("health_check_failed", err);
    return "unavailable";
  }
}
