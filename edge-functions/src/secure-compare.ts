import crypto from "node:crypto";

/**
 * Constant-time string equality. Both sides are hashed first, so the inputs may
 * differ in length: timingSafeEqual throws on a length mismatch, and returning
 * early on one would tell the caller how long the secret is.
 */
export function secureCompare(a: string, b: string): boolean {
  const digest = (value: string) =>
    crypto.createHash("sha256").update(value, "utf8").digest();
  return crypto.timingSafeEqual(digest(a), digest(b));
}
