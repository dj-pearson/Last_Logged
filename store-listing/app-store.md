# App Store Connect

Limits are checked by `scripts/check-store-listing.py`, and so is guideline 2.3.10: nothing Apple shows may name another mobile platform. Every claim in the description has a row in [claims.md](claims.md).

## Listing

| Field | Value |
|---|---|
| App name (30) | Last Logged |
| Subtitle (30) | When did I last do that? |
| Primary category | Productivity |
| Secondary category | Lifestyle |
| Bundle ID | com.pearsonmedia.lastlogged |
| SKU | lastlogged-ios-001 |
| Price | Free, with in-app purchases |
| Support URL | https://lastlogged.com/support |
| Account deletion page | https://lastlogged.com/delete-account (in the description; deletion itself is in the app) |
| Marketing URL | https://lastlogged.com |
| Privacy policy URL | https://lastlogged.com/privacy |
| License agreement | Apple's Standard EULA (leave the field at its default; the description links the Terms of Use) |
| Copyright | 2026 Pearson Media LLC |

### Promotional text (170)

```text
Furnace filter, oil change, flea tablet, the call you keep meaning to make. Log it with one tap, see how long it's been, and get a reminder when it's due again.
```

### Keywords (100)

```text
reminder,tracker,habit,maintenance,chores,home,car,pet,recurring,filter,household,upkeep,service
```

### Description (4000)

```text
When did you last change the furnace filter? Get the car serviced? Call your brother?

Last Logged keeps the answer. Tap once when you do something, and it counts the days from there. Choose an interval, and it reminds you when it's time to do it again.

WHAT PEOPLE TRACK
• Home: HVAC filters, smoke detector batteries, gutters
• Car: oil changes, tire rotation, brake checks
• Pets: vet checkups, flea and tick treatment, heartworm pills
• Yourself: haircuts, dentist, eye exams
• People: a call to your parents, a date night

Start from a list of templates or type your own.

HOW IT WORKS
• One tap logs it. Add a note or pick an earlier date if you need to
• An icon and a few words say what's on track, due soon or overdue
• Reminders at any interval from one day up
• Home Screen widgets show what's due next, and log it with a tap
• Lock Screen widgets, with Premium, keep the next one in view
• A Live Activity confirms what you just logged
• The history of each tracker, with your notes and the usual gap between logs

YOURS TO KEEP
• Works without a connection and without an account
• Sign in, and your trackers sync between your devices
• Export everything to a file and import it again, or save your history as a spreadsheet (CSV)
• Lock the app with Face ID or Touch ID
• No ads

FREE
Five active trackers, the last ten entries for each, reminders, the small widget, sync, export and import.

PREMIUM
Unlimited trackers, the full history of each one, and every widget size. If you go back to the free plan nothing is deleted: older entries are hidden, and you keep every tracker you have.

Premium is a subscription, monthly ($3.99) or yearly ($24.99), or a single payment of $59.99 for good. These are US prices; the app shows yours before you buy. Payment is charged to your Apple Account. A subscription renews automatically unless you cancel at least 24 hours before the end of the current period, in your Apple Account settings.

Help: https://lastlogged.com/support
Delete your account: https://lastlogged.com/delete-account
Terms: https://lastlogged.com/terms
Privacy: https://lastlogged.com/privacy
```

## App Review

- Sign-in is optional, so most of the app can be reviewed without an account.
- For the parts that need one, the owner creates a review account before submission and types its address and password straight
  into App Store Connect. **Never write the password in this repository.**
- Purchases: tap the plus button until five trackers exist, then once more, or open Settings and tap See Premium.
- Account deletion: Settings, Account, Delete Account. With Sign in with Apple the app asks Apple to confirm, and the server then
  revokes the token (DEPLOYMENT.md, Apple token revocation).
- Contact: support@lastlogged.com

| Question | Answer | Why |
|---|---|---|
| Uses encryption? | Exempt | `ITSAppUsesNonExemptEncryption` is false in `LastLogged/Info.plist`: only HTTPS and Apple's own encryption |
| Third-party content? | No | All text and artwork is original |
| Advertising identifier? | No | There's no ad SDK and no tracking prompt |
| Account needed? | No | It only turns on sync |
| Account deletion in the app? | Yes | Settings, Account |
| Privacy answers | | [app-privacy.md](app-privacy.md) |
| Age rating | | [age-rating.md](age-rating.md) |

The provisioning profiles need these capabilities, which match `LastLogged/LastLogged.entitlements`: App Groups
(`group.com.pearsonmedia.lastlogged`), Push Notifications, Associated Domains (`lastlogged.com`) and Sign in with Apple.
A missing one fails the archive, before review.
