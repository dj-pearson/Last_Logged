/**
 * Turns a RevenueCat webhook event into what it means for a customer's access.
 *
 * Event semantics: https://www.revenuecat.com/docs/integrations/webhooks/event-types-and-fields
 *
 * Only events that start or end access are mapped. Everything else, including
 * types RevenueCat adds later, changes nothing: an unknown event must never
 * grant premium.
 */

const PREMIUM_ENTITLEMENT = "premium";
const LIFETIME_PRODUCT = "lifetime";

/** The fields we read. RevenueCat sends more, and may omit or null any of them. */
export interface RevenueCatEvent {
  id?: string | null;
  type?: string | null;
  event_timestamp_ms?: number | null;
  environment?: string | null;
  app_user_id?: string | null;
  original_app_user_id?: string | null;
  aliases?: string[] | null;
  product_id?: string | null;
  entitlement_id?: string | null;
  entitlement_ids?: string[] | null;
  transaction_id?: string | null;
  original_transaction_id?: string | null;
  expiration_at_ms?: number | null;
  cancel_reason?: string | null;
  transferred_from?: string[] | null;
  transferred_to?: string[] | null;
}

/** Argument of the SQL function apply_billing_event(). */
export interface BillingRequest {
  event_id: string;
  event_type: string;
  event_at: string;
  environment: string | null;
  product_id: string | null;
  action: "grant" | "revoke" | "transfer";
  app_user_ids: string[];
  transferred_from?: string[];
  purchase_key?: string;
  is_lifetime?: boolean;
  expires_at?: string | null;
}

export type Interpretation =
  | { kind: "apply"; request: BillingRequest }
  | { kind: "ignore"; reason: string }
  | { kind: "invalid"; reason: string };

const GRANTS = new Set([
  "INITIAL_PURCHASE",
  "RENEWAL",
  "UNCANCELLATION",
  "NON_RENEWING_PURCHASE",
  "SUBSCRIPTION_EXTENDED",
  "REFUND_REVERSED",
]);

function actionFor(event: RevenueCatEvent): BillingRequest["action"] | null {
  const type = event.type ?? "";
  if (GRANTS.has(type)) return "grant";
  if (type === "EXPIRATION") return "revoke";
  if (type === "TRANSFER") return "transfer";
  // Cancelling turns off renewal; the customer has paid until EXPIRATION.
  // CUSTOMER_SUPPORT is the one reason that means the money went back.
  if (type === "CANCELLATION" && event.cancel_reason === "CUSTOMER_SUPPORT") return "revoke";
  return null;
}

function isLifetime(event: RevenueCatEvent): boolean {
  if (event.product_id === LIFETIME_PRODUCT) return true;
  // Promotional lifetime grants have their own product id and no expiry.
  return (
    (event.type === "NON_RENEWING_PURCHASE" || event.type === "REFUND_REVERSED") &&
    event.expiration_at_ms == null
  );
}

function strings(values: (string | null | undefined)[]): string[] {
  return [...new Set(values.filter((v): v is string => typeof v === "string" && v !== ""))];
}

function list(value: unknown): string[] {
  return Array.isArray(value) ? strings(value) : [];
}

export function interpretEvent(event: RevenueCatEvent, allowSandbox: boolean): Interpretation {
  if (typeof event.type !== "string" || event.type === "") {
    return { kind: "invalid", reason: "missing event type" };
  }

  const action = actionFor(event);
  if (!action) return { kind: "ignore", reason: "no_access_change" };
  if (event.environment === "SANDBOX" && !allowSandbox) {
    return { kind: "ignore", reason: "sandbox" };
  }

  if (typeof event.id !== "string" || event.id === "") {
    return { kind: "invalid", reason: "missing event id" };
  }
  const at = new Date(event.event_timestamp_ms ?? NaN);
  if (Number.isNaN(at.getTime())) {
    return { kind: "invalid", reason: "missing or unusable event_timestamp_ms" };
  }

  const common = {
    event_id: event.id,
    event_type: event.type,
    event_at: at.toISOString(),
    environment: event.environment ?? null,
    product_id: event.product_id ?? null,
  };

  if (action === "transfer") {
    const to = list(event.transferred_to);
    const from = list(event.transferred_from);
    if (to.length === 0 && from.length === 0) {
      return { kind: "invalid", reason: "transfer names no customers" };
    }
    return {
      kind: "apply",
      request: { ...common, action, app_user_ids: to, transferred_from: from },
    };
  }

  const ids = strings([
    event.app_user_id,
    event.original_app_user_id,
    ...list(event.aliases),
  ]);
  if (ids.length === 0) return { kind: "invalid", reason: "missing app_user_id" };

  if (action === "grant") {
    // RevenueCat sends null when the product is attached to no entitlement, and
    // then the apps do not unlock anything either.
    const entitlements = strings([...list(event.entitlement_ids), event.entitlement_id]);
    if (!entitlements.includes(PREMIUM_ENTITLEMENT)) {
      return { kind: "ignore", reason: "not_premium_entitlement" };
    }
  }

  const purchaseKey =
    event.original_transaction_id || event.transaction_id || event.product_id;
  // The expiry of a temporary outage grant names no purchase, and the grant
  // itself was never recorded, so there is nothing to end.
  if (!purchaseKey) return { kind: "ignore", reason: "no_purchase_reference" };

  const expires = new Date(event.expiration_at_ms ?? NaN);
  return {
    kind: "apply",
    request: {
      ...common,
      action,
      app_user_ids: ids,
      purchase_key: purchaseKey,
      is_lifetime: isLifetime(event),
      expires_at: Number.isNaN(expires.getTime()) ? null : expires.toISOString(),
    },
  };
}
