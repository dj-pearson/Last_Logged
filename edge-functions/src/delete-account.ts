import { Hono } from "hono";
import { supabase } from "./supabase.js";
import { log, logError } from "./logger.js";
import { authenticateUser } from "./user-auth.js";
import { readAppleCode, revokeAppleToken } from "./apple-revoke.js";
import { deleteRevenueCatCustomer } from "./revenuecat-api.js";

export const deleteAccount = new Hono();

/**
 * Clients wipe local data after a 200, so a 200 means everything is gone.
 *
 * Deleting the auth user is one transaction: public.users and every table that
 * refers to it go with it through ON DELETE CASCADE (supabase/tests/profiles.test.sql).
 * RevenueCat goes first, because once the auth user is gone the caller has no
 * token left to try again with. Apple goes last: revoking ends the person's
 * sign-in, which must not happen to an account that then fails to delete.
 */
deleteAccount.post("/delete-account", async (c) => {
  const auth = await authenticateUser(c);
  if ("response" in auth) return auth.response;
  const appleCode = await readAppleCode(c);
  if ("gone" in auth) {
    // A retry after a lost response. Without this the app could never learn
    // that the first attempt worked.
    log("account_already_deleted", {}, c);
    if (appleCode) await revokeAppleToken(appleCode, c);
    return c.json({ success: true });
  }
  const authId = auth.user.id;

  try {
    await deleteRevenueCatCustomer(authId);
  } catch (err) {
    logError("delete_account_revenuecat_failed", err, { authId }, c);
    return c.json({ error: "Failed to delete account. Please try again." }, 502);
  }

  try {
    const { error } = await supabase.auth.admin.deleteUser(authId);
    // Not found: a parallel request got there first.
    if (error && error.status !== 404 && error.code !== "user_not_found") throw error;
  } catch (err) {
    logError("delete_account_failed", err, { authId }, c);
    return c.json({ error: "Failed to delete account. Please try again." }, 500);
  }

  log("account_deleted", { authId }, c);
  if (appleCode) await revokeAppleToken(appleCode, c);
  return c.json({ success: true });
});
