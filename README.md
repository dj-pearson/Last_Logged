# Last Logged

Last Logged remembers when you last did the jobs that come round again: the furnace filter, the dog's flea tablet, a call to
your parents. Log one with a tap, see how long it's been, and get a reminder when it's due.

There's an iOS app, an Android app and a website, on one self-hosted backend. The apps are free with an optional Premium
purchase, work offline, and don't need an account.

## How it fits together

```mermaid
flowchart LR
  ios[iOS app<br/>SwiftUI, SwiftData] --> supa
  android[Android app<br/>Compose, Room] --> supa
  ios --> edge
  android --> edge
  supa[(Supabase<br/>Postgres, Auth)]
  edge[Edge service<br/>Node, Hono] --> supa
  ios --> rc[RevenueCat]
  android --> rc
  rc -- webhook --> edge
  edge --> push[APNs, FCM]
  site[Website<br/>Astro] -- finishes email links --> supa
```

The local database is the source of truth while someone uses the app. Signing in turns on sync, which talks to Supabase directly
under row level security. The edge service does what a client can't be trusted with: purchase webhooks, account deletion,
export and server reminders. Plans, sync rules, routes and links are settled in
[docs/platform-contract.md](docs/platform-contract.md), which every part has to follow.

| Path | What's in it |
|---|---|
| `LastLogged/`, `LastLoggedWidget/` | iOS app and widget |
| `LastLoggedTests/`, `LastLoggedUITests/` | Their unit tests, and UI tests that also take screenshots |
| `android/` | Android app |
| `edge-functions/` | Edge service, deployed as one container |
| `supabase/` | Database migrations and their tests |
| `website/` | lastlogged.com |
| `store-listing/` | App Store and Play copy, privacy answers and graphics |
| `scripts/` | Checks and tools used by CI and operators |
| `docs/` | The platform contract |
| `prd.json`, `progress.txt`, `CLAUDE.md`, `ralph.sh` | Backlog, work log and instructions for the coding agent |

## Run it locally

Node comes from `.nvmrc` (`nvm use`). No part needs production credentials to build or to run its tests.

**iOS.** Xcode 26 on macOS.

```bash
cp LastLogged/Config/Secrets.example.xcconfig LastLogged/Config/Secrets.xcconfig
open LastLogged.xcodeproj
xcodebuild test -project LastLogged.xcodeproj -scheme LastLogged -destination 'platform=iOS Simulator,name=<a simulator you have>'
scripts/check-ios-strings.sh
```

**Android.** JDK 17 and the Android SDK.

```bash
cd android
cp local.properties.example local.properties    # then set sdk.dir
./gradlew test lint assembleDebug
```

**Edge service.** Needs a Supabase project to talk to when running, but not for the tests.

```bash
cd edge-functions
npm ci
cp .env.example .env    # then fill it in
node --env-file=.env --import tsx src/index.ts
npm run typecheck && npm run lint && npm test
```

**Database.** With Postgres 16 installed, this starts a temporary server, applies every migration and runs the SQL tests. Never
point it at a real project.

```bash
supabase/tests/run.sh
```

**Website.**

```bash
cd website
npm ci
npm run dev             # http://localhost:4321
npm run check && npm run build && npm run check:browser
```

**Repository checks.** What `repo-checks.yml` runs on every pull request:

```bash
pip install pyyaml pillow
scripts/check-workflows.py
scripts/check-deployment-doc.py
scripts/check-store-listing.py
scripts/check-node-version.sh
scripts/test-ci-scripts.sh
```

## More

- [DEPLOYMENT.md](DEPLOYMENT.md): setup, releases, backup and restore, incidents
- [CONTRIBUTING.md](CONTRIBUTING.md): how changes get in
- [SECURITY.md](SECURITY.md): reporting a vulnerability
- [CHANGELOG.md](CHANGELOG.md): what changed
- Customers: support@lastlogged.com

Copyright Pearson Media LLC. The repository is readable by anyone, but no license has been granted to use the code.
