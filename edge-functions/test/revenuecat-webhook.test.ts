import { describe, it, expect, beforeEach, vi } from 'vitest';
import crypto from 'node:crypto';

const AUTH = 'Bearer webhook-authorization-value';
const SIGNING_SECRET = 'whsec_test_signing_secret';
const USER = '4bedb450-8ef2-41e9-b475-0800200c9a66';
const OTHER_USER = '00005a1c-6091-4f81-be77-f0a83a271ab6';

process.env.RATE_LIMIT_STORE = 'memory';
process.env.REVENUECAT_WEBHOOK_AUTH = AUTH;

const db = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }));
vi.mock('../src/supabase.js', () => ({ supabase: db }));

const { createApp } = await import('../src/app.js');
const app = createApp();

// Field for field the shape of RevenueCat's published sample payloads.
const BASE = {
  event_timestamp_ms: 1658726378679,
  product_id: 'premium_monthly',
  period_type: 'NORMAL',
  purchased_at_ms: 1658726374000,
  expiration_at_ms: 1661404774000,
  environment: 'PRODUCTION',
  entitlement_id: null,
  entitlement_ids: ['premium'],
  presented_offering_id: null,
  transaction_id: '123456789012346',
  original_transaction_id: '123456789012345',
  is_family_share: false,
  country_code: 'US',
  app_user_id: USER,
  aliases: ['$RCAnonymousID:8069238d6049ce87cc529853916d624c'],
  original_app_user_id: '$RCAnonymousID:87c6049c58069238dce29853916d624c',
  currency: 'USD',
  price: 3.99,
  price_in_purchased_currency: 3.99,
  subscriber_attributes: { $email: { updated_at_ms: 1662955084635, value: 'customer@example.test' } },
  store: 'APP_STORE',
  takehome_percentage: 0.7,
  offer_code: null,
  id: '12345678-1234-1234-1234-123456789012',
  app_id: '1234567890',
};

const LIFETIME = { product_id: 'lifetime', expiration_at_ms: null };

let nextIp = 0;
function send(body: string, headers: Record<string, string> = {}) {
  return app.fetch(
    new Request('http://localhost/webhooks/revenuecat', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: AUTH,
        'x-forwarded-for': `10.2.${Math.floor(nextIp / 250)}.${nextIp++ % 250}`,
        ...headers,
      },
      body,
    })
  );
}
const sendEvent = (event: Record<string, unknown>) =>
  send(JSON.stringify({ api_version: '1.0', event: { ...BASE, ...event } }));

const lastRequest = () => db.rpc.mock.calls.at(-1)?.[1].p_request;

beforeEach(() => {
  db.rpc.mockReset().mockResolvedValue({ data: { outcome: 'applied', tier: 'premium' }, error: null });
  db.from.mockReset();
  delete process.env.REVENUECAT_WEBHOOK_SIGNING_SECRET;
  delete process.env.REVENUECAT_ALLOW_SANDBOX;
  process.env.REVENUECAT_WEBHOOK_AUTH = AUTH;
});

describe('Authorization header', () => {
  const body = JSON.stringify({ api_version: '1.0', event: { ...BASE, type: 'RENEWAL' } });

  it('accepts the configured value', async () => {
    expect((await send(body)).status).toBe(200);
    expect(db.rpc).toHaveBeenCalledOnce();
  });

  it.each([
    ['empty', ''],
    ['wrong, same length', AUTH.replace(/.$/, 'X')],
    ['a prefix of the value', AUTH.slice(0, -1)],
    ['longer', `${AUTH}x`],
    ['the value without its scheme', 'webhook-authorization-value'],
  ])('rejects a header that is %s', async (_label, header) => {
    expect((await send(body, { Authorization: header })).status).toBe(401);
    expect(db.rpc).not.toHaveBeenCalled();
  });

  it('refuses everything when the server has no value configured', async () => {
    delete process.env.REVENUECAT_WEBHOOK_AUTH;
    expect((await send(body, { Authorization: '' })).status).toBe(503);
    expect(db.rpc).not.toHaveBeenCalled();
  });
});

describe('HMAC signature, when a signing secret is configured', () => {
  // Spacing that JSON.stringify would not reproduce: the check must use raw bytes.
  const body = `{ "api_version": "1.0",\n  "event": ${JSON.stringify({ ...BASE, type: 'RENEWAL', note: 'é' })} }`;
  const now = () => Math.floor(Date.now() / 1000);
  const sign = (t: number | string, text = body, secret = SIGNING_SECRET) =>
    `t=${t},v1=${crypto.createHmac('sha256', secret).update(`${t}.${text}`).digest('hex')}`;
  const sendSigned = (signature?: string, text = body) =>
    send(text, signature === undefined ? {} : { 'X-RevenueCat-Webhook-Signature': signature });

  beforeEach(() => {
    process.env.REVENUECAT_WEBHOOK_SIGNING_SECRET = SIGNING_SECRET;
  });

  it('accepts a fresh, correct signature', async () => {
    expect((await sendSigned(sign(now()))).status).toBe(200);
  });

  it('tolerates four minutes of clock difference', async () => {
    expect((await sendSigned(sign(now() - 240))).status).toBe(200);
    expect((await sendSigned(sign(now() + 240))).status).toBe(200);
  });

  it.each([
    ['is missing', () => undefined],
    ['is over five minutes old', () => sign(now() - 330)],
    ['is dated over five minutes ahead', () => sign(now() + 330)],
    ['uses another secret', () => sign(now(), body, 'other')],
    ['covers another body', () => sign(now(), body.replace(USER, OTHER_USER))],
    ['has a timestamp that was changed afterwards', () => sign(now() - 1000).replace(/t=\d+/, `t=${now()}`)],
    ['is truncated', () => sign(now()).slice(0, -10)],
    ['is not in the t=,v1= format', () => 'garbage'],
    ['has a timestamp that is not a number', () => sign('NaN')],
  ])('rejects one that %s', async (_label, make) => {
    expect((await sendSigned(make())).status).toBe(401);
    expect(db.rpc).not.toHaveBeenCalled();
  });

  it('still requires the Authorization header', async () => {
    const res = await send(body, { 'X-RevenueCat-Webhook-Signature': sign(now()), Authorization: 'no' });
    expect(res.status).toBe(401);
  });
});

describe('events that change access', () => {
  it.each([
    ['INITIAL_PURCHASE', {}, 'grant', false],
    ['INITIAL_PURCHASE of a trial', { type: 'INITIAL_PURCHASE', period_type: 'TRIAL', price: 0 }, 'grant', false],
    ['RENEWAL', {}, 'grant', false],
    ['UNCANCELLATION', {}, 'grant', false],
    ['SUBSCRIPTION_EXTENDED', {}, 'grant', false],
    ['REFUND_REVERSED', {}, 'grant', false],
    ['REFUND_REVERSED of lifetime', { type: 'REFUND_REVERSED', ...LIFETIME }, 'grant', true],
    ['NON_RENEWING_PURCHASE', LIFETIME, 'grant', true],
    [
      'NON_RENEWING_PURCHASE, promotional and permanent',
      { type: 'NON_RENEWING_PURCHASE', product_id: 'rc_promo_premium_lifetime', period_type: 'PROMOTIONAL', store: 'PROMOTIONAL', expiration_at_ms: null },
      'grant',
      true,
    ],
    [
      'NON_RENEWING_PURCHASE, promotional for a month',
      { type: 'NON_RENEWING_PURCHASE', product_id: 'rc_promo_premium_monthly', period_type: 'PROMOTIONAL', store: 'PROMOTIONAL' },
      'grant',
      false,
    ],
    ['EXPIRATION', { expiration_reason: 'UNSUBSCRIBE' }, 'revoke', false],
    ['EXPIRATION after a pause', { type: 'EXPIRATION', expiration_reason: 'SUBSCRIPTION_PAUSED' }, 'revoke', false],
    ['CANCELLATION for a refund', { type: 'CANCELLATION', cancel_reason: 'CUSTOMER_SUPPORT', price: -3.99 }, 'revoke', false],
    [
      'CANCELLATION for a lifetime refund',
      { type: 'CANCELLATION', cancel_reason: 'CUSTOMER_SUPPORT', ...LIFETIME },
      'revoke',
      true,
    ],
  ])('%s', async (name, fields, action, lifetime) => {
    const res = await sendEvent({ type: name, ...fields });

    expect(res.status).toBe(200);
    expect(db.rpc.mock.calls.map(([name]) => name)).toEqual(['apply_billing_event']);
    expect(lastRequest()).toMatchObject({
      event_id: BASE.id,
      event_at: '2022-07-25T05:19:38.679Z',
      action,
      is_lifetime: lifetime,
      purchase_key: '123456789012345',
      app_user_ids: [USER, BASE.original_app_user_id, BASE.aliases[0]],
    });
  });

  it('TRANSFER, which has no app_user_id or product', async () => {
    const res = await send(
      JSON.stringify({
        api_version: '1.0',
        event: {
          app_id: '1234567890',
          event_timestamp_ms: 1658726378679,
          id: 'CD489E0E-5D52-4E03-966B-A7F17788E432',
          store: 'APP_STORE',
          transferred_from: [OTHER_USER.toUpperCase()],
          transferred_to: [USER],
          type: 'TRANSFER',
          environment: 'PRODUCTION',
        },
      })
    );
    expect(res.status).toBe(200);
    expect(lastRequest()).toMatchObject({
      action: 'transfer',
      app_user_ids: [USER],
      transferred_from: [OTHER_USER.toUpperCase()],
    });
  });

  it('sends no personal data to the event store', async () => {
    await sendEvent({ type: 'RENEWAL' });
    expect(JSON.stringify(lastRequest())).not.toContain('customer@example.test');
  });
});

describe('events that change nothing', () => {
  it.each([
    ['TEST', {}],
    ['CANCELLATION', { cancel_reason: 'UNSUBSCRIBE' }],
    ['CANCELLATION', { cancel_reason: 'BILLING_ERROR' }],
    ['CANCELLATION', { cancel_reason: 'DEVELOPER_INITIATED' }],
    ['CANCELLATION', { cancel_reason: 'PRICE_INCREASE' }],
    ['BILLING_ISSUE', { grace_period_expiration_at_ms: null }],
    ['PRODUCT_CHANGE', { new_product_id: 'premium_annual' }],
    ['SUBSCRIPTION_PAUSED', { auto_resume_at_ms: 1661404774000 }],
    ['INVOICE_ISSUANCE', {}],
    ['TEMPORARY_ENTITLEMENT_GRANT', {}],
    ['SUBSCRIBER_ALIAS', {}],
    ['PURCHASE_REDEEMED', {}],
    ['VIRTUAL_CURRENCY_TRANSACTION', {}],
    ['EXPERIMENT_ENROLLMENT', {}],
    ['EXPERIMENT_EXPOSURE', {}],
    ['PRICE_INCREASE_CONSENT_REQUIRED', {}],
    ['PRICE_INCREASE_CONSENT_APPROVED', {}],
    ['SOMETHING_REVENUECAT_ADDS_LATER', {}],
    ['NON_RENEWING_PURCHASE', { product_id: '2100_tokens', expiration_at_ms: null, entitlement_ids: ['coins'] }],
    ['INITIAL_PURCHASE', { entitlement_ids: null }],
    ['EXPIRATION', { product_id: null, transaction_id: null, original_transaction_id: null }],
  ])('%s %j is acknowledged without a database call', async (type, fields) => {
    const res = await sendEvent({ type, ...fields });
    expect(res.status).toBe(200);
    await expect(res.json()).resolves.toMatchObject({ success: true, outcome: 'ignored' });
    expect(db.rpc).not.toHaveBeenCalled();
    expect(db.from).not.toHaveBeenCalled();
  });

  it('a sandbox purchase, unless the deployment opts in', async () => {
    const event = { type: 'INITIAL_PURCHASE', environment: 'SANDBOX' };
    expect((await sendEvent(event)).status).toBe(200);
    expect(db.rpc).not.toHaveBeenCalled();

    process.env.REVENUECAT_ALLOW_SANDBOX = 'true';
    expect((await sendEvent(event)).status).toBe(200);
    expect(lastRequest()).toMatchObject({ action: 'grant', environment: 'SANDBOX' });
  });
});

describe('results', () => {
  it.each(['duplicate', 'stale', 'unknown_user'])('answers 200 for %s and says so', async (outcome) => {
    db.rpc.mockResolvedValue({ data: { outcome }, error: null });
    const res = await sendEvent({ type: 'RENEWAL' });
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body).toMatchObject({ outcome });
    expect(body).not.toHaveProperty('tier');
  });

  it('answers 500 when the database fails, so RevenueCat retries', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'timeout' } });
    expect((await sendEvent({ type: 'RENEWAL' })).status).toBe(500);
  });

  it.each([
    ['not JSON', '{'],
    ['null', 'null'],
    ['no event', '{"api_version":"1.0"}'],
    ['an event without a type', JSON.stringify({ event: { ...BASE } })],
    ['an event without an id', JSON.stringify({ event: { ...BASE, type: 'RENEWAL', id: null } })],
    ['an event without a time', JSON.stringify({ event: { ...BASE, type: 'RENEWAL', event_timestamp_ms: null } })],
    ['a transfer between nobody', JSON.stringify({ event: { ...BASE, type: 'TRANSFER' } })],
  ])('answers 400 for %s', async (_label, body) => {
    expect((await send(body)).status).toBe(400);
    expect(db.rpc).not.toHaveBeenCalled();
  });
});
