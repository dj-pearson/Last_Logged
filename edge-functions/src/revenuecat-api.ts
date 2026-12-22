const TIMEOUT_MS = 10_000;

/**
 * Removes the customer record at RevenueCat. Does nothing without
 * REVENUECAT_SECRET_API_KEY. Throws unless RevenueCat confirms.
 *
 * App User IDs are the auth user id in lowercase (docs/platform-contract.md).
 * This does not cancel a store subscription; only the customer can.
 */
export async function deleteRevenueCatCustomer(authId: string): Promise<void> {
  const key = process.env.REVENUECAT_SECRET_API_KEY;
  if (!key) return;

  const response = await fetch(
    `https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(authId.toLowerCase())}`,
    {
      method: "DELETE",
      headers: { Authorization: `Bearer ${key}` },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    }
  );
  await response.body?.cancel();
  // 404: never a customer, or already deleted.
  if (!response.ok && response.status !== 404) {
    throw new Error(`RevenueCat customer deletion failed (${response.status})`);
  }
}
