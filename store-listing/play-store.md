# Google Play Console

Limits are checked by `scripts/check-store-listing.py`. Every claim in the description has a row in [claims.md](claims.md).

## Listing

| Field | Value |
|---|---|
| App name (30) | Last Logged |
| Package name | com.pearsonmedia.lastlogged |
| Default language | English (United States) |
| App or game | App |
| Price | Free, with in-app purchases |
| Category | Productivity |
| Tags | Choose from the console's list: To-do list, Calendar and reminders, Household |
| Contact email | support@lastlogged.com |
| Website | https://lastlogged.com |
| Privacy policy | https://lastlogged.com/privacy |
| Support page | https://lastlogged.com/support |
| Account deletion URL | https://lastlogged.com/delete-account |
| App icon | [graphics/play-icon-512.png](graphics/play-icon-512.png) |
| Feature graphic | [graphics/play-feature-graphic.png](graphics/play-feature-graphic.png) |

### Short description (80)

```text
See how long it's been since you did a chore, and get reminded when it's due
```

### Full description (4000)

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
• Widgets on your home screen show what's overdue
• The history of each tracker, with your notes and the usual gap between logs

YOURS TO KEEP
• Works without a connection and without an account
• Sign in, and your trackers sync between Android, iPhone and iPad
• Export everything to a file, and import it again on any phone
• Lock the app with your fingerprint, face or screen lock
• No ads

FREE
Five active trackers, the last ten entries for each, reminders, the small widget, sync, export and import.

PREMIUM
Unlimited trackers, the full history of each one, and every widget size. If you go back to the free plan nothing is deleted: older entries are hidden, and you keep every tracker you have.

Premium is a subscription, monthly ($3.99) or yearly ($24.99), or a single payment of $59.99 for good. These are US prices; the app shows yours before you buy. A subscription renews automatically until you cancel it in Google Play.

Help: https://lastlogged.com/support
Delete your account: https://lastlogged.com/delete-account
Terms: https://lastlogged.com/terms
Privacy: https://lastlogged.com/privacy
```

Play rejects emoji, repeated punctuation, rankings, testimonials and phrases like "download now" in these fields.

Feature graphic alt text (140): `The question "When did I last?" above three chores with bars showing the days since each: one overdue, one due soon, one on track.`

## App content declarations

| Form | Answer |
|---|---|
| Data safety | [app-privacy.md](app-privacy.md#google-play-data-safety) |
| Content rating | [age-rating.md](age-rating.md#google-play) |
| Ads | No ads |
| App access | All features work without signing in, except sync and account deletion. Give Google the review account, typed into the console only |
| Target audience | 18 and over is the simplest true answer: the app isn't designed for children |
| News, health, finance, government | No to each |
| Advertising ID | Not used |

## Testing and purchases

- License testers (Settings, License testing) buy without being charged.
- A personal developer account created after November 2023 has to run a closed test before it can publish. Check whether this
  applies to the account, since it adds weeks.
