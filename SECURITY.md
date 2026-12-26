# Security policy

## Reporting a vulnerability

Please report it privately, not in a public issue:

- [Open a private report on GitHub](https://github.com/dj-pearson/Last_Logged/security/advisories/new), or
- email support@lastlogged.com with "Security" in the subject.

Say what you found, how to reproduce it, and what someone could do with it. Test only with your own account, and stop as soon
as you see data that isn't yours. Good-faith reports made this way are welcome.

## What's covered

The iOS and Android apps, the edge service, the database schema and its access rules, lastlogged.com, and the workflows in this
repository. Problems in a service we use (Supabase, RevenueCat, Cloudflare and so on) belong with that vendor, unless our
configuration causes them.

Fixes go into the newest release of each app and the live server. Older app versions aren't patched.

## How the system is protected

- Every table with user data has row level security. Clients use a public key that can reach only their own rows.
- The service role key exists only on the edge service.
- Only the RevenueCat webhook changes `subscription_tier`. It checks a shared secret and ignores repeated events.
- Session tokens are kept in the iOS Keychain and in the Android app's private storage. All traffic uses TLS.
- Crash reports leave out tracker names, notes and email addresses.
- Workflow actions are pinned to commits. CodeQL, dependency review and a secret scan run on every pull request.

The public (anon) Supabase key, the RevenueCat SDK keys and the Sentry DSNs ship inside the apps by design. Finding one isn't a
vulnerability. A way to read or change someone else's data with one is.

## For maintainers

On a leaked secret: rotate first ([DEPLOYMENT.md](DEPLOYMENT.md#rotate-a-secret)), then look at what it was used for. Removing it
from the history doesn't make it secret again. If personal data may have been exposed, the owner decides with counsel who has to
be told; some deadlines are as short as 72 hours.
