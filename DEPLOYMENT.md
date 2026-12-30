# Deployment and operations

How to set up, release, check and recover **Last Logged**: the iOS app, the Android app, the edge service, the database and
the website. Cross-platform rules (plans, sync, routes, links) live in [docs/platform-contract.md](docs/platform-contract.md).

`scripts/check-deployment-doc.py` runs in CI. It compares the routes, headers, environment variables, cron schedules, secrets
and repository variables below with the code, and fails when they differ. Change both in one pull request.

Values marked **owner** aren't in this repository. Record where each one is kept in the [owner's sheet](#owners-sheet).

## Pieces

| Piece | Runs on | Released by |
|---|---|---|
| Database and auth | Self-hosted Supabase | `scripts/migrate-push.sh`, by hand, before the edge service |
| Edge service (`edge-functions/`) | Coolify, one container | `deploy-edge-functions.yml` on a push to `main` |
| Website (`website/`) | Cloudflare Pages, project `lastlogged-website` | `deploy-website.yml` on a push to the default branch (`ralph/mvp-v1`) |
| Android app (`android/`) | Google Play | `deploy-android.yml` on a `vX.Y.Z` tag |
| iOS app (`LastLogged/`) | App Store Connect | `deploy-ios.yml` on a `vX.Y.Z` tag |

Release in that order. The apps assume the newest schema and routes; the server has to keep accepting older apps.

## 1. Database

### Apply migrations

Files in `supabase/migrations/` run in name order. Take a [backup](#database-backup) first. Apply them **before** the edge service that
goes with them is deployed: its jobs call functions the migrations create, and a push to `main` deploys the service by itself. So
migrate from the branch, then merge.

```bash
scripts/migrate-push.sh "$DATABASE_URL"        # or a file with a DATABASE_URL= line, or no argument and DATABASE_URL set
```

It prints the database it reached, lists what is pending (a dry run), applies only that, and runs the two access checks below.
`DATABASE_URL` connects as `postgres`, the role that owns the schema, never as `supabase_admin`. It is an **owner** value, kept with the
database host in the [owner's sheet](#owners-sheet). No workflow migrates, so it is not a GitHub secret.

**The ledger.** `public.schema_migrations` has a row per applied file: `filename`, `checksum` (SHA-256 of the file), `applied_at`,
`applied_by`. It has row level security and no grants for `anon` or `authenticated`, so the API can't read it. The runner underneath,
`scripts/apply-migrations.sh`, reads it:

| Command | Does |
|---|---|
| `scripts/apply-migrations.sh` | Applies what the ledger doesn't have. Each file and its ledger row commit together; the first failure stops the run |
| `--dry-run` | Lists what is pending and changes nothing |
| `--status` | Every file: applied (when, by whom), pending, or changed since it was applied |
| `--baseline` | Records every pending file as applied without running it, for a database built before the ledger existed |
| `--verify-idempotent` | Re-runs every applied file in a rolled-back transaction and fails if one errors or changes the schema or data. Takes the migrations' locks: scratch databases and CI only |

It connects with `DATABASE_URL` or the `PG*` variables and holds an advisory lock, so two runs can't interleave. It refuses to run when
an applied file has changed: don't edit an applied migration, add a new one. Every migration has to be safe to run twice (`IF NOT EXISTS`,
`CREATE OR REPLACE`, `DROP ... IF EXISTS` before `CREATE`, guarded constraints and data repairs); backend CI re-runs each one and
compares the schema before and after. The database needs Supabase's `auth` schema first (`auth.users`, `auth.uid()`); CI stands it in
with `supabase/tests/setup/supabase_stub.sql`.

Then check that nothing is open that shouldn't be. Both queries must return no rows:

```sql
-- tables without row level security
select relname from pg_class
where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity;

-- security definer functions without a fixed search_path
select proname from pg_proc
where pronamespace = 'public'::regnamespace and prosecdef
  and not coalesce(array_to_string(proconfig, ',') like '%search_path=%', false);
```

### Auth settings

These are variables in the Supabase stack's own `.env` (its `docker/.env.example` documents them), not the edge service's.
Restart the auth container after a change.

| Variable | Value |
|---|---|
| `API_EXTERNAL_URL` | Public URL of the auth service, ending in `/auth/v1` |
| `SITE_URL` | `https://lastlogged.com` |
| `ADDITIONAL_REDIRECT_URLS` | `https://lastlogged.com/auth/reset-password,https://lastlogged.com/auth/confirmed` |
| `ENABLE_EMAIL_SIGNUP` | `true` |
| `ENABLE_EMAIL_AUTOCONFIRM` | `false` |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS` | From the mail provider (**owner**) |
| `SMTP_ADMIN_EMAIL`, `SMTP_SENDER_NAME` | The From address and `Last Logged` |

Without working SMTP nobody can confirm an address or reset a password. The template file ships with a fake mail server, so
this has to be set. The sending domain needs SPF, DKIM and DMARC records.

**Google.** Google Cloud Console, Credentials, OAuth client ID, type *Web application*. The redirect URI is
`API_EXTERNAL_URL` followed by `/callback`. Set `GOOGLE_ENABLED=true`, `GOOGLE_CLIENT_ID` and `GOOGLE_SECRET`, and uncomment the
matching `GOTRUE_EXTERNAL_GOOGLE_*` lines in the stack's `docker-compose.yml`. The Android build takes the same client ID as
`GOOGLE_WEB_CLIENT_ID`. Google also needs an *Android* client with the package name and the SHA-1 of the Play app signing key,
or the account picker returns nothing.

**Apple.** The app signs in natively, so no web redirect is involved. Turn on the Sign in with Apple capability for
`com.pearsonmedia.lastlogged`, then add `GOTRUE_EXTERNAL_APPLE_ENABLED: "true"` and
`GOTRUE_EXTERNAL_APPLE_CLIENT_ID: com.pearsonmedia.lastlogged` to the auth container.

**Email templates.** The stock Supabase emails don't work with this app: the link in them can only be redeemed on the phone that
asked. Ours are on the website. Add these to the auth container's environment in the stack's `docker-compose.yml`, after the
website is live:

```yaml
GOTRUE_MAILER_TEMPLATES_CONFIRMATION: https://lastlogged.com/email/confirmation
GOTRUE_MAILER_TEMPLATES_RECOVERY: https://lastlogged.com/email/recovery
GOTRUE_MAILER_SUBJECTS_CONFIRMATION: Confirm your email for Last Logged
GOTRUE_MAILER_SUBJECTS_RECOVERY: Reset your Last Logged password
```

Check it: sign up with a new address, follow the link, land on `/auth/confirmed`. Reset the password, land on
`/auth/reset-password`, sign in with the new one.

## 2. Edge service

### Routes

<!-- routes -->
| Route | Auth |
|---|---|
| `POST /delete-account` | `Authorization: Bearer <access token>` |
| `POST /export-data` | `Authorization: Bearer <access token>` |
| `POST /auth/check-rate-limit` | none |
| `POST /webhooks/revenuecat` | `Authorization` equal to `REVENUECAT_WEBHOOK_AUTH` |
| `POST /send-reminder-digest` | `Authorization: Bearer <CRON_SECRET>` |
| `POST /cleanup-old-data` | `Authorization: Bearer <CRON_SECRET>` |
| `GET /health` | none |
| `GET /health/live` | none |
<!-- /routes -->

`/health` answers 200 only when the database responds, and 503 otherwise. `/health/live` never touches the database.

### Environment

Set these on the Coolify application. The service refuses to start when a required one is missing.
`edge-functions/.env.example` has the same list with sample values.

<!-- env -->
| Variable | Required | What it is |
|---|---|---|
| `SUPABASE_URL` | yes | Public URL of the Supabase API |
| `SUPABASE_SERVICE_ROLE_KEY` | yes | Service role key. Bypasses row level security, so it stays on this server only |
| `REVENUECAT_WEBHOOK_AUTH` | yes | The exact Authorization header value typed into RevenueCat |
| `REVENUECAT_WEBHOOK_SIGNING_SECRET` | no | Set it after turning on HMAC signing in RevenueCat. Unsigned deliveries are then refused |
| `REVENUECAT_ALLOW_SANDBOX` | no | `true` lets free test purchases grant Premium. Test servers only |
| `REVENUECAT_SECRET_API_KEY` | for full deletion | RevenueCat secret key (v1). Account deletion then removes the customer there too; without it, delete them by hand |
| `CRON_SECRET` | yes | `openssl rand -hex 32`. Without it the service starts, but the two manual job routes refuse every call |
| `APNS_KEY_ID` | yes | Key ID of the APNs key |
| `APNS_TEAM_ID` | yes | Apple team ID |
| `APNS_KEY_CONTENT` | one of two | Base64 of the `.p8` file |
| `APNS_KEY_PATH` | one of two | Path of a mounted `.p8` file, if the content isn't set |
| `APNS_BUNDLE_ID` | no | Defaults to `com.pearsonmedia.lastlogged` |
| `APPLE_SIGN_IN_KEY_ID` | for iOS | Key ID of the Sign in with Apple key. See [Apple token revocation](#apple-token-revocation) |
| `APPLE_SIGN_IN_KEY_CONTENT` | for iOS | Base64 of that key's `.p8` file |
| `APPLE_SIGN_IN_TEAM_ID` | no | Apple team ID. Defaults to `APNS_TEAM_ID` |
| `APPLE_SIGN_IN_CLIENT_ID` | no | The app's bundle ID. Defaults to `APNS_BUNDLE_ID` |
| `APNS_PRODUCTION` | yes | `true` for App Store and TestFlight builds, `false` for builds run from Xcode |
| `FCM_PROJECT_ID` | for Android | `project_id` in the Firebase service account JSON |
| `FCM_CLIENT_EMAIL` | for Android | `client_email` in the same file |
| `FCM_PRIVATE_KEY` | for Android | `private_key` in the same file; `\n` escapes are fine |
| `APP_VERSION` | yes | `$SOURCE_COMMIT`, which Coolify expands to the deployed commit. The deploy waits for it |
| `APP_ENV` | no | `production` |
| `SENTRY_DSN` | no | Blank turns crash reporting off |
| `TRUSTED_PROXY_COUNT` | no | Proxies of ours in front of the service. Defaults to 1, Coolify's. Too low and everyone shares one rate limit; too high and callers can fake their address. [How to check](#client-address) |
| `TRUST_CF_CONNECTING_IP` | no | `true` only if Cloudflare is in front and the service can't be reached around it |
| `RATE_LIMIT_STORE` | no | Leave unset in production. `memory` is for local work without a database |
| `PORT` | no | Defaults to 3000 |
<!-- /env -->

### Client address

The rate limits count per address, so the service has to know which entry of `X-Forwarded-For` to believe. Set `TRUSTED_PROXY_COUNT` to
the number of our own proxies in front of it: 1 for Coolify alone, 2 with Cloudflare in front of Coolify. To check, send four
`POST /delete-account` calls within a minute, the first three with the header `X-Forwarded-For: 9.9.9.9` and the fourth with
`8.8.8.8`. The fourth must answer 429. If it answers 401, the number is too high. A number that's too low passes this test:
compare the masked address in the service's `rate_limit` log line with your own network.

### Apple token revocation

Apple wants an app with Sign in with Apple to revoke the person's token when they delete their account. The iOS app sends a fresh
authorization code to `POST /delete-account`, and the service exchanges and revokes it. For that it needs a key of its own:

1. Apple Developer, Certificates, Identifiers & Profiles, Keys, add a key. Tick **Sign in with Apple** and configure it for
   `com.pearsonmedia.lastlogged`. One key can carry APNs too, but separate ones can be replaced separately.
2. Download the `.p8` (Apple offers it once), store it in the password manager, and set `APPLE_SIGN_IN_KEY_ID` and
   `APPLE_SIGN_IN_KEY_CONTENT`.
3. Restart. The startup log must no longer mention Sign in with Apple.

Check it: delete a test account made with Sign in with Apple. The log shows `apple_token_revoked`, and the app is gone from
Settings, Apple Account, Sign in with Apple on that phone. Revoking never blocks a deletion. If the log says `apple_revoke_failed`,
the account is deleted all the same, and the reason (`invalid_client` for a wrong key, team or bundle ID) is in the same line.

### Deploy

In Coolify: Dockerfile build pack, base directory `/edge-functions`, branch `main`, health check path `/health/live`,
and **Auto Deploy off**. With it on, Coolify ships a commit before its tests finish.

A push to `main` that touches `edge-functions/` runs the checks, triggers Coolify, then polls `/health` for up to 15 minutes.
It fails unless the service reports the new commit. Coolify always builds the newest commit on `main`, so a run also fails when another
commit landed in between. Start a new run then, since re-running the old one waits for the old commit. To run it by hand: `gh workflow run deploy-edge-functions.yml --ref main`.

### Scheduled jobs

The service schedules its own jobs. Don't add external cron for them.

<!-- cron -->
| Schedule (UTC) | Job |
|---|---|
| `0 * * * *` | Reminder digest, for people whose own reminder hour it is |
| `20 * * * *` | Billing replay: purchases that arrived before we knew whose they were |
| `30 3 * * *` | Cleanup of deleted rows after 90 days, and of expired operational rows |
<!-- /cron -->

The digest covers only people with more than 64 active reminders, because iOS can't hold more on the device; everyone else is
reminded by their phone. Each person gets at most one a day, so running it twice sends nothing twice.

The routes exist for manual runs:

```bash
curl -fsS -X POST "$EDGE_FUNCTIONS_URL/send-reminder-digest" -H "Authorization: Bearer $CRON_SECRET"
curl -fsS -X POST "$EDGE_FUNCTIONS_URL/cleanup-old-data" -H "Authorization: Bearer $CRON_SECRET"
```

### Check it

```bash
curl -fsS "$EDGE_FUNCTIONS_URL/health"
# Each of these must print 401
curl -s -o /dev/null -w '%{http_code}\n' -X POST "$EDGE_FUNCTIONS_URL/webhooks/revenuecat" -d '{}'
curl -s -o /dev/null -w '%{http_code}\n' -X POST "$EDGE_FUNCTIONS_URL/send-reminder-digest"
curl -s -o /dev/null -w '%{http_code}\n' -X POST "$EDGE_FUNCTIONS_URL/export-data"
curl -s -o /dev/null -w '%{http_code}\n' -X POST "$EDGE_FUNCTIONS_URL/delete-account"
```

## 3. Purchases (RevenueCat)

The same three products in both stores, all attached to the entitlement `premium` and to the current offering:

| Product | Type | List price |
|---|---|---|
| `premium_monthly` | auto-renewing | $3.99 a month |
| `premium_annual` | auto-renewing | $24.99 a year |
| `lifetime` | one-time | $59.99 |

RevenueCat needs an App Store Connect in-app purchase key for iOS and a Play service account JSON for Android.

Webhook, under Integrations, Webhooks:

- URL: `EDGE_FUNCTIONS_URL` followed by `/webhooks/revenuecat`
- Authorization header: the same string as `REVENUECAT_WEBHOOK_AUTH`, character for character
- Environment: production only, unless a test server is receiving the sandbox events

Send a test event from that page. It must show 200.

## 4. Push notifications

**iOS.** One APNs key (`.p8`) from Apple Developer, Keys. TestFlight and App Store builds use the production APNs host, builds
run from Xcode use the sandbox, and tokens don't carry over between them.

**Android.** A Firebase project with the app `com.pearsonmedia.lastlogged`. Its `google-services.json` goes into the
`GOOGLE_SERVICES_JSON` secret; a service account key supplies the three `FCM_` values.

Check it: sign in on a device, allow notifications, and look for a new row in `user_devices` with platform `ios` or `android`.

## 5. App links

Both apps claim `https://lastlogged.com/tracker/<id>`, `/share/*` and `/open`. The website build writes the two association
files from `APPLE_TEAM_ID` and `ANDROID_SHA256_CERT`. A deploy fails without the team ID. The certificate exists only once the
app is in Play Console, so it may stay blank until `PUBLIC_PLAY_STORE_URL` is set; until then the deploy warns and
`assetlinks.json` is an empty list. It is the **app signing key** (Test and release, App integrity), not the upload key.

`deploy-website.yml` runs on a push to the repository's default branch (`ralph/mvp-v1` today, since `main` holds only the
first commit) that touches `website/`, and by hand with `gh workflow run deploy-website.yml --ref ralph/mvp-v1`. Its first step
fails unless the secrets `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `APPLE_TEAM_ID`,
`SUPABASE_URL` and `SUPABASE_ANON_KEY` are set; the `PUBLIC_` variables may stay blank until the store listings are live.
See section 6.

```bash
curl -fsS https://lastlogged.com/.well-known/apple-app-site-association
curl -fsS https://lastlogged.com/.well-known/assetlinks.json
adb shell pm get-app-links com.pearsonmedia.lastlogged    # must say "verified", once Android ships
```

The path list exists in `website/src/config/app-association.ts`, `android/.../util/DeepLinks.kt` and
`LastLogged/Utilities/DeepLinkRouter.swift`. Change all three together.

## 6. GitHub Actions secrets and variables

Secrets, under Settings, Secrets and variables, Actions:

<!-- secrets -->
| Secret | Used by | What it is |
|---|---|---|
| `SUPABASE_URL` | Android, iOS, Website | Public URL of the Supabase API, without a path |
| `SUPABASE_ANON_KEY` | Android, iOS, Website | Public (anon) key |
| `REVENUECAT_ANDROID_API_KEY` | Android | RevenueCat public key for the Play app |
| `REVENUECAT_IOS_API_KEY` | iOS | RevenueCat public key for the App Store app |
| `TELEMETRYDECK_APP_ID` | Android, iOS | Optional. Blank turns analytics off |
| `SENTRY_DSN_ANDROID` | Android | Optional. Blank turns crash reporting off |
| `SENTRY_DSN_IOS` | iOS | Optional. Blank turns crash reporting off |
| `GOOGLE_WEB_CLIENT_ID` | Android | Web OAuth client ID. Blank hides Google sign-in |
| `GOOGLE_SERVICES_JSON` | Android | Whole contents of `google-services.json` |
| `ANDROID_KEYSTORE_BASE64` | Android | `base64 -w0` of the upload keystore |
| `ANDROID_KEYSTORE_PASSWORD` | Android | Keystore password |
| `ANDROID_KEY_ALIAS` | Android | Key alias |
| `ANDROID_KEY_PASSWORD` | Android | Key password |
| `PLAY_SERVICE_ACCOUNT_JSON` | Android | Service account allowed to release this one app |
| `IOS_ASC_KEY_ID` | iOS | App Store Connect API key ID. The key manages the profiles and uploads. Unless the certificate below is a distribution one, it also needs the Admin role, so export can use a cloud-managed distribution certificate |
| `IOS_ASC_ISSUER_ID` | iOS | App Store Connect API issuer ID |
| `IOS_ASC_KEY_BASE64` | iOS | Base64 of that key's `.p8` file |
| `IOS_DEV_CERT_BASE64` | iOS | Base64 of an Apple Development (or Apple Distribution) certificate `.p12`, with its private key |
| `IOS_DEV_CERT_PASSWORD` | iOS | Password of that `.p12` |
| `IOS_TEAM_ID` | iOS | Apple team ID |
| `APPLE_TEAM_ID` | Website | Apple team ID again, for the association file |
| `ANDROID_SHA256_CERT` | Website | SHA-256 of the Play app signing key. Blank until the app is in Play; needed once `PUBLIC_PLAY_STORE_URL` is set |
| `CLOUDFLARE_API_TOKEN` | Website | Token limited to editing Cloudflare Pages |
| `CLOUDFLARE_ACCOUNT_ID` | Website | Cloudflare account ID |
| `COOLIFY_WEBHOOK_URL` | Edge service | The application's deploy webhook URL |
| `COOLIFY_API_TOKEN` | Edge service | Coolify token with only the `deploy` permission |
<!-- /secrets -->

Variables, on the Variables tab of the same page. None of them is secret:

<!-- vars -->
| Variable | Used by | What it is |
|---|---|---|
| `EDGE_FUNCTIONS_URL` | Android, iOS, Edge service | `https://` address of the edge service, no trailing slash. Both store releases refuse to build without it: Delete Account needs it |
| `RUNNER_MACOS` | iOS | Runner label for the iOS release, for example the self-hosted Mac's. Blank uses GitHub's `macos-26` |
| `PUBLIC_APP_STORE_URL` | Website | App Store listing. Blank until the app is live |
| `PUBLIC_PLAY_STORE_URL` | Website | Play listing. Blank until the app is live |
| `PUBLIC_APPLE_APP_ID` | Website | Numeric App Store ID, for the Safari banner |
<!-- /vars -->

The website is built in GitHub Actions, so variables set in the Cloudflare dashboard have no effect on it. Facts for its legal and
support pages (hosting country, postal address, governing law and so on) go in `website/src/config/owner.ts`;
`npm run check:launch` lists the ones still missing, and each deploy warns about them.

**iOS release values.** `deploy-ios.yml` needs `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `REVENUECAT_IOS_API_KEY`, the six `IOS_`
secrets and the `EDGE_FUNCTIONS_URL` variable, and stops before building, naming every one that is missing. `TELEMETRYDECK_APP_ID`
and `SENTRY_DSN_IOS` are optional. It writes `Secrets.xcconfig` with each URL's slashes split as `https:/$()/host`, because xcconfig
reads `//` as a comment and would leave the app `https:`, then checks that the Release build settings carry the real URLs. Signing is
automatic: the API key fetches a profile for the app and one for the widget, so there are no profile secrets. A build without
`EDGE_FUNCTIONS_URL`, or with a URL that lost its host, stops at launch in `AppSecrets.validate()` rather than reaching review with a
Delete Account that can't work.

### Repository settings

- Default branch `main`, with branch protection requiring the CI checks.
- Environment `play-production` with at least one required reviewer. The Android workflow refuses a production release
  without one. `play-testing`, `play-dry-run`, `edge-production` and `website-production` are created on first use.
- Dependabot alerts and security updates on. Secret scanning with push protection on.
- Tag protection for `v*`, since a tag starts both store releases.

## 7. Releasing

1. CI is green on `main`, and `CHANGELOG.md` and `store-listing/whats-new.md` describe the release.
2. Database migrations are applied and the edge service is live on the commit.
3. Tag it: `git tag v1.2.3 && git push origin v1.2.3`. The tag must be plain `vX.Y.Z`.

**Android.** The tag builds, signs and uploads to the internal track. A missing secret fails the run before anything is built.
`versionCode` is the workflow run number and must only ever go up; pass `version_code` when a manual upload got ahead of it.
To publish further:

```bash
gh workflow run deploy-android.yml --ref v1.2.3 -f track=production -f version=1.2.3 -f user_fraction=0.1
```

Production waits for a reviewer, then reaches the given share of users (10% by default). Play doesn't offer a staged rollout for
an app's very first production release, so that one needs `user_fraction=1`. Raise the share in Play Console once crash rates
look normal. `-f dry_run=true` builds without uploading and is the only kind of run that may be unsigned. The AAB and R8
mapping are attached to each run; Play gets the mapping too.

**iOS.** The tag archives and uploads to TestFlight. Submit for review in App Store Connect, with phased release on. A dry run
checks the secrets, signing and build settings without uploading, and keeps the IPA on the run:

```bash
gh workflow run deploy-ios.yml -f upload=false
```

**First release only.** Google wants the first AAB uploaded by hand in Play Console before its API accepts any, and while the app is
still a *draft app* there, the API refuses finished releases ("Only releases with status draft may be created on draft app"). Take the
signed AAB from a `-f dry_run=true` run and upload it by hand until the first release has been published. The answers for
both stores are in [store-listing/](store-listing/).

### Smoke test on real devices

- [ ] Sign up with email; the confirmation arrives and its link works. Reset the password
- [ ] Sign in with Apple on iOS and Google on Android
- [ ] Add trackers: five work, the sixth shows the paywall
- [ ] Buy monthly with a test account: the sixth now works, and `users.subscription_tier` changes within a minute
- [ ] Restore purchases after a reinstall
- [ ] Log a tracker on one device and see it on another. Edit and delete that log
- [ ] Turn on airplane mode, log, reconnect, and see it sync
- [ ] A due reminder arrives; its log button works
- [ ] The widget shows the most overdue tracker. On iOS, log from it
- [ ] Export data from Settings and open the file
- [ ] Delete the account: the auth user, trackers and logs are gone, and the app is back to a clean start

## 8. Runbook

### Who to tell

| What | Who |
|---|---|
| Anything customer-facing is down | The on-call person in the [owner's sheet](#owners-sheet) |
| Questions from customers | support@lastlogged.com |
| A suspected leak or intrusion | [SECURITY.md](SECURITY.md), then rotate, then assess who has to be notified |

Watch `/health` from an outside monitor every minute and alert after three failures. Alert on new Sentry issues, and on failed
backups. Vendor status pages: Cloudflare, RevenueCat, Apple, Google Play, Firebase.

### Something is wrong

| Symptom | Look at | Usual fix |
|---|---|---|
| `/health` returns 503 | Database container, disk space, `SUPABASE_URL` | Free disk or restart the database |
| `/health` doesn't answer | Coolify deployment log | A required variable is missing (the log names it), or [roll back](#roll-back) |
| Purchases don't unlock on the server | RevenueCat webhook page | 401 there means the Authorization header and `REVENUECAT_WEBHOOK_AUTH` differ. Fix, then [replay](#replay-webhooks) |
| No confirmation emails | Auth container log | SMTP credentials or the sending domain |
| Links open the browser, not the app | The two association files | Wrong team ID or certificate. Phones cache the answer, so reinstall to retest |
| No Android reminders from the server | Startup log | An `FCM_` value is missing |
| Everyone is signed out | Whether `JWT_SECRET` changed | Expected after a rotation. Anon and service keys must be reissued too |

### Database backup

Nightly on the database host, as a role that can read the `auth` schema:

```bash
DATABASE_URL=... scripts/db-backup.sh /var/backups/lastlogged
```

It writes the dump, its SHA-256 and the row counts. A dump contains names, email addresses, password hashes and notes, so
encrypt it (`age -r <public key>`) before copying it to storage on a different provider. Suggested retention is 14 daily and 8 weekly
copies; whatever is chosen has to match what the privacy policy says about deleted data. On managed Supabase, turn on point-in-time recovery too.

**Test the restore every month** and after each schema change, against a scratch Postgres and never production:

```bash
docker run --rm -d --name drill -e POSTGRES_PASSWORD=drill -p 55432:5432 postgres:17
DRILL_DATABASE_URL=postgresql://postgres:drill@127.0.0.1:55432/postgres \
  scripts/db-restore-drill.sh /var/backups/lastlogged/lastlogged-<timestamp>.dump
docker stop drill
```

The scratch server has to be the same major version as production, or newer. The drill checks the checksum, restores into a new database, compares row counts, looks for profiles without a login and for
tables without row level security, prints how long it took, and drops the database. Write the date and duration in the owner's sheet.

### Restore for real

1. Stop writes: stop the edge service and the Supabase API gateway. The apps keep working offline and sync later.
2. Dump the damaged database as well. It may hold rows the backup doesn't.
3. Bring up an **empty** Supabase stack at the same version, with the same `JWT_SECRET`, so existing sessions stay valid.
4. Check out the commit that was live when the backup was made and run `scripts/migrate-push.sh`. That rebuilds the schema,
   the policies and the sign-up trigger from the migrations.
5. Load the rows as `supabase_admin`. Triggers have to stay off, or the sign-up trigger creates every profile a second time. The
   backup has its own copy of the migration ledger, so empty the one step 4 wrote:

   ```bash
   psql "$DATABASE_URL" -c 'TRUNCATE public.schema_migrations'
   pg_restore --dbname="$DATABASE_URL" --data-only --disable-triggers --single-transaction \
     --schema=auth --table=users --table=identities lastlogged-<timestamp>.dump
   pg_restore --dbname="$DATABASE_URL" --data-only --disable-triggers --single-transaction \
     --schema=public lastlogged-<timestamp>.dump
   ```

6. Compare the row counts: `psql "$DATABASE_URL" -XqAt -f scripts/db-row-counts.sql` against the backup's `.counts` file.
7. Return to `main` and run `scripts/migrate-push.sh` for anything newer than the backup.
8. Start the services, run the checks in section 2, and [replay](#replay-webhooks) the webhooks sent since the backup.

Phones push only what changed locally, so rows synced after the backup and lost with the server don't come back by themselves.

### Roll back

| Piece | How |
|---|---|
| Edge service | Coolify, the application, **Rollback**, pick the last good commit. Then `git revert` the bad one on `main`, or the next deploy brings it back |
| Website | Cloudflare Pages, `lastlogged-website`, Deployments, **Rollback to this deployment**. Then revert on the default branch (`ralph/mvp-v1`) |
| Android | Play Console, the release, **Halt rollout**. An installed version can't be taken back, so ship a fix with a higher `versionCode` |
| iOS | App Store Connect, **Pause phased release**, then an expedited review for the fix |
| Database | Don't reverse a migration by hand under pressure. Write a new one that repairs it; restore only when data is lost |

A rolled-back edge service still runs against the new schema, so migrations only add, and removals wait for a later release.

### Replay webhooks

RevenueCat retries a failed delivery 5 times over about 80 minutes and then stops. After a longer outage, open Integrations,
Webhooks, pick the failed events and choose **Retry**. Replaying is safe: the service ignores an event id it has already
processed and an event older than the last one it applied. Don't *disable* the webhook during an outage; events are then
never sent.

Purchases that arrived before their owner signed in need nothing from you: the service tries them again every hour. To do it now,
run `SELECT public.replay_unmatched_billing_events();` as the service role.

Purchases keep working on the device through all of this, because the apps read the entitlement from RevenueCat directly.

### Rotate a secret

Make the new value, set it everywhere it's used, check, then revoke the old one. Do it on a leak, when someone with access
leaves, and yearly.

| Secret | Also update | Effect |
|---|---|---|
| `REVENUECAT_WEBHOOK_AUTH` | The header in RevenueCat, right after the redeploy | Deliveries in between fail and are retried |
| `CRON_SECRET` | Anyone who runs the jobs by hand | None for users |
| `REVENUECAT_SECRET_API_KEY` | Nothing else | None |
| Supabase `JWT_SECRET` | `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY`, a website deploy, and **new app releases**, since both apps ship the anon key | Signs everyone out, and older app versions stop syncing. Only for a proven leak |
| Database password | The Supabase stack, the backup job | Restart of the stack |
| APNs key | `APNS_KEY_ID` with `APNS_KEY_CONTENT` | None. Apple allows two keys, so overlap them |
| Sign in with Apple key | `APPLE_SIGN_IN_KEY_ID` with `APPLE_SIGN_IN_KEY_CONTENT` | None. Accounts deleted in between aren't revoked at Apple |
| Firebase service account key | `FCM_CLIENT_EMAIL`, `FCM_PRIVATE_KEY` | None if overlapped |
| Android upload key | The three password and alias secrets | Needs a key reset request in Play Console. Users aren't affected |
| `PLAY_SERVICE_ACCOUNT_JSON`, `IOS_ASC_KEY_BASE64` with its ID, `CLOUDFLARE_API_TOKEN`, `COOLIFY_API_TOKEN` | Nothing else | None |

### Observability

Sentry projects: iOS, Android, edge service. Reporting is off wherever the DSN is blank. After a release, trigger one test
error per project and confirm that it holds no tracker name, note or email address.

## Owner's sheet

Kept outside this public repository, in the company password manager. It needs:

- On-call person and backup, with phone numbers
- Coolify URL, database host and its provider and region, edge service URL
- `DATABASE_URL` for migrations, as `postgres`
- Where backups go, who holds the decryption key, date and duration of the last restore drill
- Owner of each account: Apple Developer, Google Play, RevenueCat, Cloudflare, Firebase, Google Cloud, Sentry, TelemetryDeck,
  mail provider, domain registrar
- The Android upload keystore and its passwords
- Renewal dates: Apple membership, signing certificate, domain
