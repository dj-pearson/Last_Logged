# Claims and their evidence

Every bullet in the two store descriptions has a row here. `scripts/check-store-listing.py` fails when a bullet has no row or
when the quoted code is gone; `scripts/check-store-listing.py --lines` prints the current line number of each piece of evidence.
Quoted text rather than line numbers, because those shift with every edit. The check proves that the code is there, not that it works:
that takes the smoke test in [DEPLOYMENT.md](../DEPLOYMENT.md#smoke-test-on-real-devices).

| Claim | iOS | Android |
|---|---|---|
| Home: HVAC filters, smoke detector batteries, gutters | `LastLogged/Utilities/CategoryTemplates.swift` has `HVAC Filter`, `LastLogged/Utilities/CategoryTemplates.swift` has `Smoke Detector Batteries`, `LastLogged/Utilities/CategoryTemplates.swift` has `Gutter Cleaning` | `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `HVAC Filter`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Smoke Detector Batteries`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Gutter Cleaning` |
| Car: oil changes, tire rotation, brake checks | `LastLogged/Utilities/CategoryTemplates.swift` has `Oil Change`, `LastLogged/Utilities/CategoryTemplates.swift` has `Tire Rotation`, `LastLogged/Utilities/CategoryTemplates.swift` has `Brake Inspection` | `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Oil Change`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Tire Rotation`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Brake Inspection` |
| Pets: vet checkups, flea and tick treatment, heartworm pills | `LastLogged/Utilities/CategoryTemplates.swift` has `Vet Checkup`, `LastLogged/Utilities/CategoryTemplates.swift` has `Flea/Tick Treatment`, `LastLogged/Utilities/CategoryTemplates.swift` has `Heartworm` | `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Vet Checkup`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Flea/Tick Treatment`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Heartworm` |
| Yourself: haircuts, dentist, eye exams | `LastLogged/Utilities/CategoryTemplates.swift` has `Haircut`, `LastLogged/Utilities/CategoryTemplates.swift` has `Dental C`, `LastLogged/Utilities/CategoryTemplates.swift` has `Eye Exam` | `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Haircut`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Dental C`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Eye Exam` |
| People: a call to your parents, a date night | `LastLogged/Utilities/CategoryTemplates.swift` has `Call Parents`, `LastLogged/Utilities/CategoryTemplates.swift` has `Date Night` | `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Call Parents`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt` has `Date Night` |
| One tap logs it. Add a note or pick an earlier date if you need to | `LastLogged/Views/Home/HomeView.swift` has `logCompletion`, `LastLogged/Views/Home/QuickLogSheet.swift` has `DatePicker`, `LastLogged/Views/Home/QuickLogSheet.swift` has `text: $notes` | `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/home/HomeViewModel.kt` has `fun logCompletion`, `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/home/HomeScreen.kt` has `DatePicker` |
| Colors show what's on track, due soon and overdue | `LastLogged/Views/Home/HomeView.swift` has `.foregroundStyle(urgencyColor)` | `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/home/HomeScreen.kt` has `UrgencyLevel.DUE_SOON` |
| Reminders at any interval from one day up | `LastLogged/Services/NotificationService.swift` has `UNUserNotificationCenter`, `LastLogged/Views/Home/AddTrackerView.swift` has `reminderInterval` | `android/app/src/main/java/com/pearsonmedia/lastlogged/service/NotificationService.kt` has `fun schedule`, `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/home/AddTrackerScreen.kt` has `nterval` |
| Home Screen widgets show what's overdue, and the larger ones log with a tap | `LastLoggedWidget/LastLoggedWidget.swift` has `.systemSmall, .systemMedium, .systemLarge`, `LastLoggedWidget/LastLoggedWidget.swift` has `LogCompletionIntent(`, `LastLoggedWidget/LogCompletionIntent.swift` has `struct LogCompletionIntent: AppIntent` | Not claimed |
| Widgets on your home screen show what's overdue | Not claimed | `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/widget/LastLoggedWidget.kt` has `GlanceAppWidget`, `android/app/src/main/java/com/pearsonmedia/lastlogged/util/WidgetItems.kt` has `verdue` |
| A Live Activity confirms what you just logged | `LastLogged/Services/LiveActivityManager.swift` has `Activity.request`, `LastLoggedWidget/LastLoggedLiveActivity.swift` has `ActivityConfiguration` | Not claimed |
| The history of each tracker, with the date of each log | `LastLogged/Views/Detail/TrackerDetailView.swift` has `completionLogs` | Worded differently below |
| The history of each tracker, with your usual gap between logs | Not claimed: iOS has no average yet (IOS-021), and shows no notes in the history | `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/detail/TrackerDetailViewModel.kt` has `avgIntervalDays` |
| Works without a connection and without an account | `LastLogged/LastLoggedApp.swift` has `ModelContainer`, `LastLogged/ContentView.swift` has `OnboardingView` | `android/app/src/main/java/com/pearsonmedia/lastlogged/data/local/AppDatabase.kt` has `RoomDatabase`, `android/app/src/main/java/com/pearsonmedia/lastlogged/ui/navigation/AppNavHost.kt` has `NavRoutes.Onboarding` |
| Sign in, and your trackers sync between your devices | `LastLogged/Sync/SyncRows.swift` has `completion_logs`, `LastLogged.xcodeproj/project.pbxproj` has `TARGETED_DEVICE_FAMILY = "1,2"` | Same feature, worded for Play below |
| Sign in, and your trackers sync between Android, iPhone and iPad | Same feature, worded for the App Store above | `android/app/src/main/java/com/pearsonmedia/lastlogged/service/SyncService.kt` has `class SyncService` |
| Export everything to a file whenever you like | `LastLogged/ViewModels/SettingsViewModel.swift` has `func exportDataLocally` | `android/app/src/main/java/com/pearsonmedia/lastlogged/util/DataExporter.kt` has `fun buildExportJson` |
| Lock the app with Face ID or Touch ID | `LastLogged/Services/BiometricService.swift` has `deviceOwnerAuthentication`, `LastLogged/Info.plist` has `NSFaceIDUsageDescription` | Not claimed |
| Lock the app with your fingerprint, face or screen lock | Not claimed | `android/app/src/main/java/com/pearsonmedia/lastlogged/service/BiometricService.kt` has `DEVICE_CREDENTIAL` |
| No ads | No ad SDK: `LastLogged.xcodeproj/project.pbxproj` has `XCRemoteSwiftPackageReference` for four packages, none of them for ads | No ad SDK: `android/app/build.gradle.kts` has `dependencies {`, with none for ads |
| Free and Premium limits | `LastLogged/Services/RevenueCatService.swift` has `premium` | `android/app/src/main/java/com/pearsonmedia/lastlogged/service/RevenueCatService.kt` has `premium` |

## Things the listings must not say

- A Mac app, or sync through iCloud. Neither exists.
- Priority sync, or that export needs Premium. Sync and export are free.
- That the Android widget logs with a tap. It opens the app.
- On the App Store: Android or Google Play. Guideline 2.3.10 forbids naming other mobile platforms.
- That status is shown by an icon or words as well as color, until both home screens do it.
- Ratings, user counts, awards or quotes, unless they are real and can be shown.
- A free trial, unless the store product has one.
