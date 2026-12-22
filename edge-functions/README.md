# Edge service

A small Node service next to Supabase: account deletion, data export, the RevenueCat webhook, the reminder digest,
the billing replay and the cleanup job. Routes and their authentication are in [docs/platform-contract.md](../docs/platform-contract.md),
deployment is in [DEPLOYMENT.md](../DEPLOYMENT.md), and every variable is explained in [.env.example](.env.example).

```bash
npm ci
npm run typecheck && npm run lint && npm test
npm run dev                  # needs a filled-in environment
../supabase/tests/run.sh     # the SQL functions this service calls
```

`test/service.test.ts` starts the real process to check signals, draining and streamed bodies.

## Reminder digest

Runs at the start of every hour. `claim_reminder_digests()` picks the users and writes a row to `digest_deliveries` before
anything is sent, so a second run, a second instance or a retry sends nothing twice. A user gets one when:

- reminders are on, and it's their `reminder_hour` (or the hour after, to catch up on a missed run) in their `timezone`;
- they have more than 64 active reminders, which is what iOS can hold by itself;
- at least one tracker is due, by `is_tracker_due()`: whole days elapsed >= interval, or never logged;
- a device was used in the last 90 days.

A token that APNs calls `BadDeviceToken` is deleted only if the same APNs environment has accepted it before.
Otherwise a wrong `APNS_PRODUCTION` would delete every iPhone.

## What cleanup deletes

Every day at 03:30 UTC, in batches. Archived trackers and their history are never touched.

| Rows | Deleted |
|---|---|
| Trackers, categories and entries the user deleted | 90 days after deletion |
| Rate-limit counters, which hold IP addresses | On the first run after their window (at most 15 minutes) ends |
| Push tokens | 180 days after the app was last opened on that device |
| Digest claims | 30 days |
| RevenueCat event records | 400 days |

## Purchases without an account

RevenueCat can report a purchase before we know whose it is: made before signing in, or moved to an anonymous id. The event
waits in `billing_events` as `unknown_user`. It's applied by the next event that names the anonymous id together with an account,
or by `replay_unmatched_billing_events()`, which runs every hour at 20 past. Each purchase ends up with one account.

## Account deletion

`POST /delete-account` deletes the auth user; everything else goes with it in the same transaction by `ON DELETE CASCADE`.
With `REVENUECAT_SECRET_API_KEY` set it deletes the RevenueCat customer first, and stops with a 502 if that fails, so the
user can try again. Without the key the RevenueCat record stays, and has to be deleted in their dashboard. Store
subscriptions aren't cancelled either way. Only the customer can do that.

The iOS app may send `{"apple_authorization_code": "..."}`. With the `APPLE_SIGN_IN_` variables set, the service then trades the code
for a refresh token and revokes it, after the account is gone. That's best effort: the answer is 200 whatever Apple says, and the
log has `apple_token_revoked`, `apple_revoke_failed` or `apple_revoke_skipped`, never the code or a token.

## Data export

`POST /export-data` is for data access requests: it returns everything the server holds, including what the apps can't see
(profile, devices, purchases, activity). The apps' own export button works offline and doesn't call it. The user's
access token is needed; for a request by email, run this as the service role instead:

```sql
SELECT public.export_user_data('<auth user id>');
```

`?format=csv` returns a zip with one file per table. Rows the user deleted aren't included. They're gone for good within 90 days.

## Rate limits and the client address

Set `TRUSTED_PROXY_COUNT` to the number of proxies in front, or `TRUST_CF_CONNECTING_IP=true` when Cloudflare is the only
way in. To check: call `POST /delete-account` four times within a minute with `X-Forwarded-For: 9.9.9.9` and then with
`8.8.8.8`. The fourth and later calls must all answer 429.

`POST /auth/check-rate-limit` only lets the apps show a friendly message. Password guessing goes straight to Supabase Auth, so
the protection has to be set there, in the `environment` of the auth container:

| Variable | Why |
|---|---|
| `GOTRUE_RATE_LIMIT_HEADER` | Per-address limits are off until this names a header your proxy sets and callers can't, such as `CF-Connecting-IP` behind Cloudflare |
| `GOTRUE_RATE_LIMIT_TOKEN_REFRESH` | Requests to `/token` per address in 5 minutes. Password sign-in is one of them |
| `GOTRUE_RATE_LIMIT_VERIFY`, `GOTRUE_RATE_LIMIT_OTP` | The same for email links and codes |
| `GOTRUE_RATE_LIMIT_EMAIL_SENT` | Emails per hour for the whole project |

CAPTCHA (`GOTRUE_SECURITY_CAPTCHA_ENABLED`) stays off: with it on, Supabase Auth refuses every sign-in without a captcha
token, and the apps don't send one.
