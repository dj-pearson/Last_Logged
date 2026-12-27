# Store listings

What goes into App Store Connect and Play Console, kept here so it's reviewed like code. Change it here first, then upload it.

| File | Contents |
|---|---|
| [app-store.md](app-store.md) | App Store text, URLs and review answers |
| [play-store.md](play-store.md) | Play text, graphics and declarations |
| [claims.md](claims.md) | Each thing the listings claim, and the code that makes it true |
| [app-privacy.md](app-privacy.md) | App Privacy and Data safety answers |
| [age-rating.md](age-rating.md) | Age rating answers |
| [screenshots.md](screenshots.md) | What to capture, and in which sizes |
| `screenshots/` | App Store screenshots, made by `scripts/export-screenshots.sh` |
| [whats-new.md](whats-new.md) | Release notes |
| `graphics/` | Play icon and feature graphic, made by `scripts/make-store-graphics.mjs` |

`scripts/check-store-listing.py` runs in CI. It checks the length limits, the graphics, that each claim's evidence still
exists, that the plan facts match the table below, and that the privacy answers match `LastLogged/PrivacyInfo.xcprivacy`.

## Plans

The source is the *Plans* table in [docs/platform-contract.md](../docs/platform-contract.md). This copy has to match it.

<!-- plans -->
| | Free | Premium (monthly, annual, lifetime) |
|---|---|---|
| Active (non-archived) trackers | 5 | Unlimited |
| History shown per tracker | Last 10 entries | Everything |
| Widgets | Small | All sizes |
| Reminders | Yes | Yes |
| Cloud sync, with an account | Yes | Yes |
| Data export | Yes | Yes |
<!-- /plans -->

List prices: $3.99 a month, $24.99 a year, $59.99 once.

## Before submitting

Only the owner can do these:

- [ ] Upload the iOS screenshots in `screenshots/` after regenerating them from the release build's code; take the Play ones as [screenshots.md](screenshots.md) says
- [ ] A review account, its password kept in the password manager and typed into the consoles
- [ ] Legal review of the privacy policy and terms, then of the answers in [app-privacy.md](app-privacy.md)
- [ ] Paid apps agreements, tax and bank details in both consoles
- [ ] The support, privacy, terms and account deletion pages live on lastlogged.com
