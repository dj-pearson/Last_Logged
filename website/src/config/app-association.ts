/**
 * Values that make Universal Links (iOS) and App Links (Android) work.
 *
 * These were previously hardcoded placeholders in `public/.well-known/`, which
 * meant the association files served from production were invalid and every
 * `https://lastlogged.com/tracker/...` link opened the website instead of the
 * app. They are now injected at build time.
 *
 * Set in the deploy environment (GitHub Actions secrets -> Cloudflare Pages):
 *   APPLE_TEAM_ID        Apple Developer -> Membership -> Team ID (10 chars)
 *   ANDROID_SHA256_CERT  SHA-256 fingerprint of the Play App Signing cert,
 *                        colon-separated uppercase hex. Play Console ->
 *                        Release -> Setup -> App signing. Exists only once the
 *                        app is in Play Console, so it may stay blank until
 *                        PUBLIC_PLAY_STORE_URL is set.
 */

export const BUNDLE_ID = 'com.pearsonmedia.lastlogged';
export const ANDROID_PACKAGE = 'com.pearsonmedia.lastlogged';

/** Paths both platforms hand off to the app. Keep in sync with DeepLinks.kt. */
export const APP_LINK_PATHS = ['/tracker/*', '/open', '/share/*'];

export const PLACEHOLDER_TEAM_ID = 'TEAMID';

export const appleTeamId = process.env.APPLE_TEAM_ID?.trim() || PLACEHOLDER_TEAM_ID;
export const androidCertFingerprint = process.env.ANDROID_SHA256_CERT?.trim() || null;

// A typo here looks fine to a crawler and is rejected by the phone, so stop it now.
if (appleTeamId !== PLACEHOLDER_TEAM_ID && !/^[A-Z0-9]{10}$/.test(appleTeamId)) {
  throw new Error('APPLE_TEAM_ID must be the 10-character Team ID.');
}
if (
  androidCertFingerprint !== null &&
  !/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(androidCertFingerprint)
) {
  throw new Error('ANDROID_SHA256_CERT must be 32 uppercase hex pairs separated by colons.');
}

export const isAppleConfigured = appleTeamId !== PLACEHOLDER_TEAM_ID;

/**
 * Build-time guard. Missing values are tolerated for local/preview builds but must
 * never reach production silently: the association files would look valid to a
 * crawler and be rejected by the phone.
 *
 * Set `REQUIRE_APP_LINKS=true` in the production deploy to make this fatal.
 */
export function warnIfMissing(): void {
  const missing: string[] = [];
  if (!isAppleConfigured) missing.push('APPLE_TEAM_ID (apple-app-site-association)');
  if (androidCertFingerprint === null) {
    if (process.env.PUBLIC_PLAY_STORE_URL?.trim()) {
      missing.push('ANDROID_SHA256_CERT (assetlinks.json), needed because PUBLIC_PLAY_STORE_URL is set');
    } else {
      console.warn(
        '[app-association] ANDROID_SHA256_CERT is not set, so assetlinks.json is empty and links open the ' +
          'website on Android. Set it before the Android app ships.'
      );
    }
  }

  if (missing.length === 0) return;

  const message = `Not set: ${missing.join(', ')}. Links will NOT open the app with this build.`;

  if (process.env.REQUIRE_APP_LINKS === 'true') {
    throw new Error(message);
  }

  console.warn(`[app-association] ${message}`);
}
