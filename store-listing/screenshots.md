# Screenshots

None exist in store sizes yet. CI's UI tests save pictures of the iOS app at 1206 x 2622, which the 6.9 inch slot doesn't accept; the
website uses some of them. Store shots have to come from a real build on each platform, because both stores require screenshots that show the app
as it is. Sizes were checked against Apple's and Google's own pages in December 2026.

## Shots, in this order

| # | Screen | Caption |
|---|---|---|
| 1 | Home, trackers in several categories, one of them overdue | When did I last…? |
| 2 | Home straight after a tap, with the undo message showing | One tap logs it |
| 3 | Tracker detail with a few months of history | Every time you did it |
| 4 | Home screen with a widget | Overdue, at a glance |
| 5 | The template list | Start from a list, or type your own |
| 6 | A reminder on the lock screen | A nudge when it's due |

The widget shot must be the small size, or say that larger ones need Premium. On iOS it may show the log button; on Android the
widget opens the app. Don't show the paywall or prices: Play forbids prices, and the App Store shows them already.

## App Store

At least 1 and at most 10 per size, PNG or JPEG, no transparency.

| Display | Portrait size (any one) | Needed? |
|---|---|---|
| iPhone, large Dynamic Island (6.9 inch) | 1320 x 2868, 1290 x 2796 or 1260 x 2736 | Yes. Smaller iPhones use these scaled down |
| iPhone, large Face ID (6.5 inch) | 1284 x 2778 or 1242 x 2688 | Only if the row above is missing |
| iPad, 13 inch | 2064 x 2752 or 2048 x 2732 | Yes, because the app runs on iPad |
| iPhone Duo | 1398 x 2034 outer, 2007 x 2853 inner | From April 2027, for apps built with the iOS 27.1 SDK or later |

## Google Play

PNG without transparency, or JPEG.

| Asset | Size | Needed? |
|---|---|---|
| App icon | 512 x 512, 32-bit PNG, 1 MB | Yes. Made: `graphics/play-icon-512.png` |
| Feature graphic | 1024 x 500, no transparency | Yes. Made: `graphics/play-feature-graphic.png` |
| Phone screenshots | 2 to 8, each side 320 to 3840 px. Use 1080 x 1920 (9:16) and at least 4 | Yes |
| 7 and 10 inch tablet screenshots | At least 4, each side 1080 to 7680 px, 9:16 or 16:9 | Recommended, since the app runs on tablets |

## Capturing

1. Use a clean install in English with made-up trackers. No real names, addresses or notes.
2. Set the status bar to 9:41 with full signal and battery.
   - iOS: `xcrun simctl status_bar booted override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3`
   - Android: turn on demo mode with
     `adb shell settings put global sysui_demo_allowed 1`, then
     `adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 0941`
3. Capture with `xcrun simctl io booted screenshot home.png`, or `adb exec-out screencap -p > home.png`.
4. Add the caption above the screen, white on `#0F5F55`, in the website's display face. Keep it readable at phone size in search results.
5. Take one more pass in dark mode if there's room; the App Store takes 10.
6. Write alt text for each Play image, 140 characters at most.
