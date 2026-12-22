import type { Context } from "hono";
import type { User } from "@supabase/supabase-js";
import { supabase } from "./supabase.js";
import { logError, logWarn } from "./logger.js";

export type AuthResult =
  | { user: User }
  /** The token is genuine, but its account no longer exists. */
  | { gone: true }
  | { response: Response };

/** Resolves the caller from `Authorization: Bearer <access token>`. */
export async function authenticateUser(c: Context): Promise<AuthResult> {
  const header = c.req.header("Authorization") ?? "";
  if (!header.startsWith("Bearer ")) {
    return { response: c.json({ error: "Missing or invalid Authorization header" }, 401) };
  }

  let failure: unknown;
  try {
    const { data, error } = await supabase.auth.getUser(header.slice(7));
    if (!error && data.user) return { user: data.user };
    failure = error;
  } catch (err) {
    failure = err;
  }

  // GoTrue checks the signature first, so this code cannot be provoked with a
  // forged token.
  const { status, code } = (failure ?? {}) as { status?: number; code?: string };
  if (code === "user_not_found") return { gone: true };

  if (status !== undefined && status >= 400 && status < 500 && status !== 429) {
    logWarn("user_auth_failed", { status, code }, c);
    return { response: c.json({ error: "Invalid or expired token" }, 401) };
  }
  // The auth server is down or slow. A 401 here would sign people out.
  logError("user_auth_unavailable", failure, { status, code }, c);
  return { response: c.json({ error: "Authentication is unavailable. Please try again." }, 503) };
}
