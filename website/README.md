# lastlogged.com

The Last Logged marketing site. Astro, built to static files, served by Cloudflare Pages. It makes no
third-party requests: fonts and icons are bundled from npm packages.

```sh
npm ci
npm run dev            # http://localhost:4321
npm run check          # types
npm run build          # builds dist/, then runs scripts/check-dist.mjs on it
npm run check:browser  # axe, layout, focus, CSP, app links and the hero demo, then check:auth
npm run check:auth     # password reset and confirmation against a mocked auth server
npm run check:launch   # facts only the owner can supply; fails until they're filled in
npm run check:plans    # site vs apps and server: free limits, templates, retention
npm run assets         # rebuilds icons and og-image.png (after npm run build)
```

`check:browser` and `assets` need Chromium: `npx playwright install chromium`.

## Where things live

- `src/config/site.ts`: contact details, store listings, plans and prices. Change a fact here, never in a page.
- `src/config/owner.ts`: response time, hosting, governing law and other facts still to be supplied.
- `src/data/`: FAQ, release notes (read from `store-listing/whats-new.md`), starter templates, and the example trackers in the app renderings.
- `src/components/HomeScreen.astro` and its neighbours: app screens rendered in HTML from the Swift layouts.
- `src/styles/global.css`: palette, type and base styles for both themes.

- `public/_headers`, `public/_redirects`: security headers and the rewrites for app links. `scripts/serve-dist.mjs`
  imitates how Cloudflare Pages applies them; `npx wrangler pages dev dist` is the real thing.
- `public/.well-known/security.txt`: the build fails when it has under 30 days left.

## Password reset and email confirmation

`/auth/reset-password` and `/auth/confirmed` finish what an auth email starts. They need `PUBLIC_SUPABASE_URL` and
`PUBLIC_SUPABASE_ANON_KEY` at build time; the build puts that origin, and only that one, in the CSP for `/auth/*`.

**The auth server must use the email templates on this site.** The iOS client uses PKCE, so Supabase's stock reset
email leads to a code that only the phone could redeem. Ours carry a token hash, which works in any browser. Add these
to the auth container of the self-hosted stack (`docker-compose.yml`) and restart it:

```yaml
GOTRUE_MAILER_TEMPLATES_CONFIRMATION: https://lastlogged.com/email/confirmation
GOTRUE_MAILER_TEMPLATES_RECOVERY: https://lastlogged.com/email/recovery
GOTRUE_MAILER_SUBJECTS_CONFIRMATION: Confirm your email for Last Logged
GOTRUE_MAILER_SUBJECTS_RECOVERY: Reset your Last Logged password
```

The templates build their link from `SITE_URL`, so that has to be `https://lastlogged.com`. Both pages redeem the token
on a tap, not on load, because mail scanners open links.

## Going live in a store

1. Set `PUBLIC_APP_STORE_URL` or `PUBLIC_PLAY_STORE_URL` (see `.env.example`). A value that isn't a real
   listing URL fails the build.
2. Set `PUBLIC_APPLE_APP_ID` for the Safari banner.
3. Download the official badges and save them as `public/badges/app-store.svg` and
   `public/badges/google-play.svg`. Without them the site uses a plain text button.
   Apple: <https://developer.apple.com/app-store/marketing/guidelines/>.
   Google: <https://play.google.com/intl/en_us/badges/>. Trim Google's built-in padding so both match in height.

## Real screenshots

`detail-iphone` and `detail-android`, each with a `-dark` version, are captures of the current apps with example data. They come from
the screenshot tests in `LastLoggedUITests/` and `android/app/src/test/`; replace them when those screens change.

The hero is still an HTML rendering, because every Home capture so far shows more than the five trackers the free plan allows. A
capture must show something a visitor can have: no more than five trackers, or a caption that says Premium.

Save a capture of the Home screen as `public/screenshots/home.webp` (or `.png`), and optionally
`home-dark.webp`. The next build puts it in the hero phone in place of the HTML rendering. Use any
phone size, crop nothing, set the clock to 9:41, and use example data rather than anyone's real trackers.

```sh
xcrun simctl io booted screenshot home.png     # iOS
adb exec-out screencap -p > home.png           # Android
cwebp -q 82 home.png -o home.webp
```

Then run `npm run build && npm run assets` so the share image shows it too.
