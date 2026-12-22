# Privacy answers

App Privacy (Apple) and Data safety (Google). They have to agree with each other, with `LastLogged/PrivacyInfo.xcprivacy`,
with the privacy policy, and with what the code does. CI compares the first table with the manifest. The owner should have
counsel read the policy and these answers before the first submission.

## What leaves the phone

| Data | When | Goes to |
|---|---|---|
| Email address, and a name if Apple or Google passes one on | Signing up | Our Supabase server |
| Trackers, categories, notes and log dates | Signed in | Our Supabase server |
| Time zone, reminder hour, and whether reminders are on | Signed in | Our Supabase server, to time server reminders |
| Push token and device name | Signed in with notifications allowed | Our Supabase server; Apple or Google delivers the message |
| Account ID, or a random one without an account | Starting the app | RevenueCat |
| Purchases | Buying or restoring | Apple or Google, RevenueCat, then only the plan name to our server |
| IP address | Any request to our server, and sign-in attempts | Our server, for rate limits; see the policy for how long |
| Which screens and actions were used | Using the app. On iOS, only while Share Usage Statistics is on | TelemetryDeck, under a hashed ID |
| A one-time code from Apple | Deleting an account made with Sign in with Apple | Our server, which passes it to Apple to end the sign-in and keeps nothing |
| Crashes and timing, with device model and OS version | A crash, and a sample of sessions | Sentry |

Without an account, trackers and notes stay on the phone. Tracker names, notes and email addresses never go to TelemetryDeck
or Sentry. Nothing is sold or used for ads, and nothing is combined with other companies' data, so the answer to *tracking* is no.

## Apple App Privacy

<!-- apple -->
| Data type | Manifest key | Linked to the person | Purposes |
|---|---|---|---|
| Name | `Name` | Yes | App Functionality |
| Email address | `EmailAddress` | Yes | App Functionality |
| Other user content | `OtherUserContent` | Yes | App Functionality |
| Other data types | `OtherDataTypes` | Yes | App Functionality |
| User ID | `UserID` | Yes | App Functionality |
| Device ID | `DeviceID` | Yes | App Functionality |
| Purchase history | `PurchaseHistory` | Yes | App Functionality |
| Product interaction | `ProductInteraction` | No | Analytics |
| Crash data | `CrashData` | No | App Functionality |
| Performance data | `PerformanceData` | No | App Functionality |
<!-- /apple -->

Product interaction can be turned off: Settings, Privacy, *Share Usage Statistics*. It's on at first, so it still has to be declared.
Crash reports don't depend on that switch.

Used for tracking: **no** for every row. Tracking domains: none.

The device ID is the push token. *Other user content* is tracker and category names and notes. *Other data types* is the time
zone and the reminder settings. Crash data isn't linked because
the user is removed from every event before it's sent (`CrashReportingService`).

## Google Play Data safety

- Collects or shares user data: **yes**. All of it encrypted in transit: **yes**.
- Account creation: email and password, and Google sign-in.
- Users can ask for deletion: **yes**. Account deletion URL: `https://lastlogged.com/delete-account`.
- Shared with third parties: **no** for every row. Google doesn't count service providers working for us as sharing.
- Processed only in memory: **no** for every row.

*Optional* means people can use the app without giving it. Signing in is optional, and so is everything that depends on it.

| Google's data type | Collected | Optional? | Purposes |
|---|---|---|---|
| Name | Yes | Optional | Account management |
| Email address | Yes | Optional | App functionality, account management |
| User IDs | Yes | Required: RevenueCat gets a random ID even without an account | App functionality, analytics |
| Purchase history | Yes | Optional | App functionality |
| App interactions | Yes | Required: the Android app has no switch for it, unlike iOS. Change this to Optional when it gets one | Analytics |
| Other user-generated content | Yes | Optional | App functionality |
| Crash logs | Yes | Required | App functionality |
| Diagnostics | Yes | Required | App functionality |
| Device or other IDs | Yes | Required: Firebase gives each installation an ID | App functionality |

Google has no type for a time zone or for settings, so those are only in the policy.

Everything else: **no**. That includes location, contacts, photos, files, messages, health and fitness, calendar, payment details
(Google handles those) and web history.

## Service providers

| Provider | Gets | For |
|---|---|---|
| Our own Supabase server, and its host | Everything in an account | Sign-in and sync |
| RevenueCat | App user ID, purchase records, device model, OS, country | Knowing who has Premium |
| TelemetryDeck | Event names, hashed ID, app version, device model | Finding out what gets used |
| Sentry | Stack traces, device model, OS, app version | Fixing crashes |
| Apple, Google | Push token and the text of a server reminder | Delivering notifications |
| Cloudflare | IP address of website visitors | Hosting lastlogged.com |

The privacy policy must name each of them.

## Changing this

Adding an SDK, an event property, a column or a header that carries personal data means updating, in one pull request, this
file, `PrivacyInfo.xcprivacy`, the privacy policy, and the answers in both consoles.
