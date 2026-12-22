import { isIP } from "node:net";
import type { Context } from "hono";

/**
 * The address to hold a caller to, and the only place that decides it.
 *
 * X-Forwarded-For grows to the right: each proxy appends the peer it saw. With
 * N proxies of our own in front, the Nth entry from the right was written by
 * the outermost one, and everything left of it is whatever the caller typed.
 *
 * TRUSTED_PROXY_COUNT (default 1, the Coolify proxy) is that N; 0 means nothing
 * is in front. TRUST_CF_CONNECTING_IP=true uses Cloudflare's header instead,
 * which is safe only when the service cannot be reached around Cloudflare.
 */
export function getClientIp(c: Context): string {
  if (process.env.TRUST_CF_CONNECTING_IP === "true") {
    const fromCloudflare = parseIp(c.req.header("cf-connecting-ip"));
    if (fromCloudflare) return fromCloudflare;
  }

  const proxies = trustedProxyCount();
  if (proxies > 0) {
    const chain = (c.req.header("x-forwarded-for") ?? "").split(",");
    // Fewer entries than proxies: the request skipped one, so trust no header.
    const forwarded = parseIp(chain[chain.length - proxies]);
    if (forwarded) return forwarded;
  }

  return parseIp(socketAddress(c)) ?? "unknown";
}

export function trustedProxyCount(): number {
  const raw = process.env.TRUSTED_PROXY_COUNT;
  return raw === undefined || raw === "" ? 1 : Number(raw);
}

/**
 * Rate-limit key. An IPv6 customer controls at least a /64, so counting single
 * addresses would hand out 2^64 budgets.
 */
export function rateLimitKey(ip: string): string {
  return isIP(ip) === 6 ? `${ipv6Groups(ip).slice(0, 4).join(":")}::/64` : ip;
}

/** For logs: enough to spot a pattern, too little to identify a household. */
export function maskIp(ip: string): string {
  if (isIP(ip) === 4) return ip.replace(/\d+$/, "0/24");
  if (isIP(ip) === 6) return `${ipv6Groups(ip).slice(0, 3).join(":")}::/48`;
  return ip;
}

function socketAddress(c: Context): string | undefined {
  // Set by @hono/node-server; absent when a test calls app.fetch directly.
  const env = c.env as { incoming?: { socket?: { remoteAddress?: string } } } | undefined;
  return env?.incoming?.socket?.remoteAddress;
}

function parseIp(value: string | undefined): string | undefined {
  // "::ffff:192.0.2.1" is how a dual-stack socket reports an IPv4 peer.
  const candidate = value?.trim().replace(/^::ffff:(?=\d+\.)/i, "");
  return candidate && isIP(candidate) ? candidate : undefined;
}

function ipv6Groups(ip: string): string[] {
  const [head, tail] = ip.split("%")[0].split("::");
  const left = head ? head.split(":") : [];
  const right = tail ? tail.split(":") : [];
  const missing = tail === undefined ? 0 : Math.max(0, 8 - left.length - right.length);
  return [...left, ...Array<string>(missing).fill("0"), ...right].map((g) => parseInt(g, 16).toString(16));
}
