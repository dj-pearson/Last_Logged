import { Hono } from "hono";
import { consumeBudget } from "./middleware.js";
import { getClientIp, maskIp, rateLimitKey } from "./client-ip.js";
import { logWarn } from "./logger.js";

export const authRateLimit = new Hono();

const WINDOW_MS = 15 * 60_000;
const MAX_ATTEMPTS = 10;

/**
 * The apps ask before a sign-in attempt so they can say "wait a few minutes".
 * This is a courtesy, not protection: an attacker talks to GoTrue directly.
 * The limits that count are GoTrue's own; see edge-functions/README.md.
 */
authRateLimit.post("/auth/check-rate-limit", async (c) => {
  const ip = getClientIp(c);
  const { count, resetAt } = await consumeBudget(`auth-attempt:${rateLimitKey(ip)}`, WINDOW_MS);
  const remaining = Math.max(0, MAX_ATTEMPTS - count);

  c.header("X-Auth-RateLimit-Remaining", String(remaining));
  c.header("X-Auth-RateLimit-Reset", String(Math.ceil(resetAt / 1000)));

  if (count > MAX_ATTEMPTS) {
    const retryAfter = Math.max(1, Math.ceil((resetAt - Date.now()) / 1000));
    logWarn("auth_rate_limit_exceeded", { ip: maskIp(ip), attempts: count }, c);
    c.header("Retry-After", String(retryAfter));
    return c.json(
      { error: "Too many authentication attempts. Please try again later.", retryAfter },
      429
    );
  }
  return c.json({ allowed: true, remaining });
});
