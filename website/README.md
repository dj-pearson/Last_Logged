# lastlogged.com

The Last Logged marketing site. Astro, built to static files, served by Cloudflare Pages. It makes no
third-party requests: fonts and icons are bundled from npm packages.

```sh
npm ci
npm run dev            # http://localhost:4321
npm run check          # types
npm run build          # builds dist/, then runs scripts/check-dist.mjs on it
npm run check:browser  # axe, layout, focus and the hero demo, against dist/
npm run check:plans    # site vs iOS vs Android: free limits and starter templates
npm run assets         # rebuilds icons and og-image.png (after npm run build)
```

`check:browser` and `assets` need Chromium: `npx playwright install chromium`.

## Where things live

- `src/config/site.ts`: contact details, store listings, plans and prices. Change a fact here, never in a page.
- `src/data/`: FAQ, starter templates, and the example trackers in the app renderings.
- `src/components/HomeScreen.astro` and its neighbours: app screens rendered in HTML from the Swift layouts.
- `src/styles/global.css`: palette, type and base styles for both themes.

## Going live in a store

1. Set `PUBLIC_APP_STORE_URL` or `PUBLIC_PLAY_STORE_URL` (see `.env.example`). A value that isn't a real
   listing URL fails the build.
2. Set `PUBLIC_APPLE_APP_ID` for the Safari banner.
3. Download the official badges and save them as `public/badges/app-store.svg` and
   `public/badges/google-play.svg`. Without them the site uses a plain text button.
   Apple: <https://developer.apple.com/app-store/marketing/guidelines/>.
   Google: <https://play.google.com/intl/en_us/badges/>. Trim Google's built-in padding so both match in height.

## Real screenshots

Save a capture of the Home screen as `public/screenshots/home.webp` (or `.png`), and optionally
`home-dark.webp`. The next build puts it in the hero phone in place of the HTML rendering. Use any
phone size, crop nothing, set the clock to 9:41, and use example data rather than anyone's real trackers.

```sh
xcrun simctl io booted screenshot home.png     # iOS
adb exec-out screencap -p > home.png           # Android
cwebp -q 82 home.png -o home.webp
```

Then run `npm run build && npm run assets` so the share image shows it too.
