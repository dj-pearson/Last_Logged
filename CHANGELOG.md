# Changelog

What changed for the people who use Last Logged or run it, newest first. Versions are git tags, `vX.Y.Z`, shared by both apps.
Finer detail is in the commit history and `progress.txt`.

## Unreleased: 1.0.0

The first release of the iOS app, the Android app, the backend and lastlogged.com.

### Apps

- Log a tracker with one tap, undo it, add a note, or pick an earlier date.
- See at a glance what's on track, due soon and overdue, by icon and words as well as color.
- Reminders at any interval, home screen widgets, and Lock Screen widgets and a Live Activity on iOS.
- Optional account with sync between iPhone, iPad and Android. Everything works offline and signed out.
- Free plan with five active trackers and the last ten entries of each. Premium lifts both limits and adds the larger widgets.
- Export and import for everyone, a CSV export on iOS, app lock, and account deletion inside the app.

### Backend

- Sync by time of edit, with deletions that reach every device.
- A premium plan can be granted only by the RevenueCat webhook, which checks who is calling and ignores repeats.
- A purchase made before signing in, or moved to another customer, reaches the right account on its own.
- Deleting an account made with Sign in with Apple also ends that sign-in at Apple.
- Row level security on every table, checked in CI.

### Website

- New design, and pages for support, account deletion, password reset and email confirmation.
- Privacy policy and terms cover Android and every service provider.

### Operations

- Pull requests are checked for all four parts, along with dependencies, secrets and code scanning.
- Releases fail when a secret is missing. Android production releases are staged and need approval.
- The edge service deploy counts as done only when the new version answers its health check.
- Tested backup and restore scripts, and a runbook in DEPLOYMENT.md.
