# Platform contract

One page that the SQL schema, edge functions, iOS app, Android app and website all have to agree on.
Change a rule here first, then change every side in the same pull request.

## Plans

| | Free | Premium (monthly, annual, lifetime) |
|---|---|---|
| Active (non-archived) trackers | 5 | Unlimited |
| History shown per tracker | Last 10 entries | Everything |
| Widgets | Small | All sizes |
| Reminders | Yes | Yes |
| Cloud sync, with an account | Yes | Yes |
| Data export | Yes | Yes |

List prices: $3.99 a month, $24.99 a year, $59.99 once. Apps always show the store's localized price.
Trial wording appears only when the store product really has an introductory offer the user is eligible for.
Entries past the free history limit are hidden, never deleted. A user over the limit after a downgrade keeps
every tracker and can log on all of them, but can't create or unarchive more until under 5.

## Identity

- `auth.users` insert fires a trigger that creates `public.users`. Clients never insert a profile.
- Clients may update only `display_name`, `agreed_to_terms_at`, `timezone`, `reminder_hour` and
  `reminders_enabled` on their own row. `subscription_tier` is written only by the RevenueCat webhook.
- Email sign-up passes `agreed_to_terms_at` (ISO 8601) and optional `full_name` in the sign-up user metadata;
  the trigger copies them.
- After sign-in, clients call RevenueCat `logIn(<auth user id, lowercase UUID>)`, and `logOut` on sign-out.
  Entitlement id: `premium`. Entitlement state on device comes from RevenueCat, not from `subscription_tier`.
- Push tokens: RPC `register_device(p_token text, p_platform text, p_device_name text)` moves the token to the
  caller. RPC `unregister_device(p_token text)` runs before sign-out. Platform is `ios` or `android`.

- After sign-in, and whenever one changes, clients update `timezone` (an IANA name; leave the column alone when
  the device only offers a name like `GMT-0600`), `reminder_hour` (0 to 23) and `reminders_enabled`.

## Sync

Tables: `tracker_categories`, `tracker_items`, `completion_logs`. All three carry:

- `client_updated_at timestamptz`: when the user made the edit, set by the client on every local change.
- `updated_at timestamptz`: server clock, set by trigger. It's the pull cursor. Clients never send it.
- `deleted_at timestamptz null`: tombstone. Clients delete by setting it; they never send DELETE.

Rules:

1. Order: pull, then push (categories, trackers, logs), then advance the cursor. The cursor moves only when the
   whole pass succeeded.
2. Conflict: last edit wins by `client_updated_at`. The server drops an update whose `client_updated_at` is older
   than the stored one (the upsert still returns success), and a client keeps a pending local row only when it's
   newer than the pulled one.
3. Cursor: the greatest server `updated_at` received, per auth user id, stored where it dies with the local
   database (never the Keychain). Pull `updated_at >= cursor - 5 minutes`, ordered by `updated_at, id`, in pages
   of 500. Applying a row twice is harmless.
4. Rows are upserted in batches of up to 200 on conflict `id`, with `user_id` = `public.users.id`. Only pending
   rows are sent. Null fields are sent as explicit nulls.
5. After a push, a row is marked synced only if it hasn't changed locally since the snapshot was taken.
6. `category_id` is required. `reminder_interval_days` null means no reminder; otherwise 1 to 3650.
   Name 1 to 100 characters, notes up to 2000, category name 1 to 50.
7. `last_completed_at` is always the greatest `completed_at` of the tracker's live logs. The server derives it and
   ignores the client's value.
8. First sign-in on a device: pull before pushing. A local default category whose name matches a remote one
   (case-insensitive) is remapped to the remote id. A local starter tracker with no logs that matches a remote
   tracker's name and category is dropped. Everything else local is adopted and pushed.
9. Sign-out: push pending rows, unregister the push token, sign out, then clear local data and cursor. If pending
   rows can't be pushed, warn the user first. If a different auth user signs in, never push the old user's rows.
10. A 401 means the session expired. A 403 or RLS error on a row is a permanent row error: record it, don't retry
    in a loop, don't sign the user out. No session at all is a normal state, not an error.
11. The server replaces `deleted_at` with its own time and caps `client_updated_at` at server time. Tombstones are
    purged after 90 days, so a client that hasn't synced for 90 days pulls everything again, and drops synced local
    rows the server no longer has.
12. "Clear all data" while signed in tombstones the rows and syncs, so it clears the account's other devices too. The
    confirmation says so.

## Edge service

Base URL is its own setting, `EDGE_FUNCTIONS_URL`, separate from `SUPABASE_URL`. When blank, the feature shows a clear
"not available" message.

| Route | Auth | Notes |
|---|---|---|
| `POST /delete-account` | `Authorization: Bearer <access token>` | 200 `{"success":true}`. Any failure is non-2xx, and retrying is safe. Clients wipe local data only after a 200, and allow 60 seconds. Optional JSON body `{"apple_authorization_code":"..."}`: the server exchanges it and revokes the user's Apple token. Revoking is best effort and never blocks deletion. |
| `POST /export-data` | Bearer | JSON. |
| `POST /auth/check-rate-limit` | none | 429 when limited. Clients fail open. |
| `POST /webhooks/revenuecat` | `Authorization` equals `REVENUECAT_WEBHOOK_AUTH` | Idempotent by event id, ordered by event time. |
| `POST /send-reminder-digest`, `POST /cleanup-old-data` | `Authorization: Bearer <CRON_SECRET>` | |
| `GET /health/live`, `GET /health` | none | Never rate limited. |

The server digest covers only users with more than 64 active reminders, because iOS can't hold more than 64 local
notifications. It goes out at the user's `reminder_hour` in their `timezone`, once per local day. A tracker is due
when `elapsed days >= interval`. A tracker with a reminder and no logs counts as due.

## Status

Overdue or due from 100% of the interval, "due soon" from 75%, on track before that. Same on every platform.
Starter templates are the same list on iOS, Android and the website; `npm run check:plans` compares them.
`LastLoggedTests/stats-vectors.json` holds shared cases for usual gap and streak, and both apps' tests run it.

## Data file

JSON export has one format on both apps, and either app can import the other's file.

## Email links

Apps pass these redirect URLs to Supabase Auth: `https://lastlogged.com/auth/reset-password` and
`https://lastlogged.com/auth/confirmed`. The website finishes the flow in the browser, so it works on any device.

## App links

`/tracker/<id>`, `/share/*`, `/open`. The website serves a fallback page for people without the app.

## Brand

Teal, from the app icon: `#1A8A7A` primary, `#0F5F55` for small text on white and pressed states, `#5CC9B8` primary in dark mode.
Status is never shown by color alone: every urgency color comes with an icon or word.
