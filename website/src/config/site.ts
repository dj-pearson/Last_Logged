/**
 * Everything about the product that more than one page states: contact details,
 * store listings, plans and prices. Pages read it from here so they can't drift.
 *
 * Plan facts come from docs/platform-contract.md. `npm run check:plans` compares
 * them with the limits compiled into the iOS and Android apps.
 */
import { existsSync } from 'node:fs';
import { join } from 'node:path';

export const SITE_NAME = 'Last Logged';
export const SITE_URL = 'https://lastlogged.com';
export const COMPANY = 'Pearson Media LLC';
export const SUPPORT_EMAIL = 'support@lastlogged.com';

export const TAGLINE = 'When did I last\u2026?';
export const DESCRIPTION =
  'Last Logged remembers when you last did the jobs that come round again, shows how long it has been, and reminds you when each one is due.';

/* ---------------------------------------------------------------- stores */

interface Store {
  /** As it reads after "Coming soon to" and "Download on". */
  label: string;
  os: string;
  /** Null until the listing is public. */
  url: string | null;
  launched: boolean;
  /** Path of the store's own badge file, once the owner has added it. */
  badge: string | null;
  badgeFile: string;
}

function readEnv(name: string): string {
  return (import.meta.env[name] ?? process.env[name] ?? '').trim();
}

/** Blank means "not launched". Anything else has to be a real listing URL. */
function listingUrl(name: string, prefix: string): string | null {
  const value = readEnv(name);
  if (value === '') return null;
  if (!value.startsWith(prefix)) {
    throw new Error(`${name} must be blank or start with ${prefix} (got "${value}").`);
  }
  return value;
}

function badge(file: string): string | null {
  return existsSync(join(process.cwd(), 'public', 'badges', file)) ? `/badges/${file}` : null;
}

function store(label: string, os: string, url: string | null, badgeFile: string): Store {
  const launched = url !== null;
  const found = badge(badgeFile);
  if (launched && !found) {
    console.warn(
      `[stores] ${label} is live but public/badges/${badgeFile} is missing; using a text button. See website/README.md.`
    );
  }
  return { label, os, url, launched, badge: found, badgeFile };
}

export const stores = {
  ios: store(
    'the App Store',
    'iPhone',
    listingUrl('PUBLIC_APP_STORE_URL', 'https://apps.apple.com/'),
    'app-store.svg'
  ),
  android: store(
    'Google Play',
    'Android',
    listingUrl('PUBLIC_PLAY_STORE_URL', 'https://play.google.com/store/apps/details?id='),
    'google-play.svg'
  ),
};

export const anyLaunched = stores.ios.launched || stores.android.launched;
export const allLaunched = stores.ios.launched && stores.android.launched;

/** One sentence on where the app can be had today. */
export const availability = allLaunched
  ? 'Last Logged is available for iPhone and Android.'
  : stores.ios.launched
    ? 'Last Logged is available for iPhone. The Android app is on its way.'
    : stores.android.launched
      ? 'Last Logged is available for Android. The iPhone app is on its way.'
      : 'Last Logged is coming to iPhone and Android. It isn\u2019t in either store yet.';

/** Numeric App Store id, for the Safari banner. Only used once the app is live. */
const appleAppId = readEnv('PUBLIC_APPLE_APP_ID');
if (appleAppId !== '' && !/^\d{6,}$/.test(appleAppId)) {
  throw new Error(`PUBLIC_APPLE_APP_ID must be the numeric App Store id (got "${appleAppId}").`);
}
export const smartBannerAppId = stores.ios.launched && appleAppId !== '' ? appleAppId : null;

export const notifyMailto = `mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent(
  'Tell me when Last Logged is out'
)}`;

/* ----------------------------------------------------------------- legal */

/** Date shown on the privacy policy and terms. Change it with their text, not with their layout. */
export const LEGAL_UPDATED = 'December 22, 2026';

/** How long a deleted entry stays on the server. `npm run check:plans` compares it with the cleanup job. */
export const TOMBSTONE_DAYS = 90;

export const deletionMailto = `mailto:${SUPPORT_EMAIL}?subject=${encodeURIComponent(
  'Delete my Last Logged account'
)}`;

/* ----------------------------------------------------------------- plans */

/** Must equal FreeTierLimits in both apps. */
export const FREE_TRACKERS = 5;
export const FREE_HISTORY = 10;

export const PRICES = { monthly: 3.99, annual: 24.99, lifetime: 59.99 } as const;

export const usd = (amount: number) => `$${amount.toFixed(2)}`;
export const annualPerMonth = usd(PRICES.annual / 12);
export const annualSaving = `${Math.floor((1 - PRICES.annual / (PRICES.monthly * 12)) * 100)}%`;

export const planRows: Array<{ feature: string; free: string; premium: string }> = [
  { feature: 'Active trackers', free: String(FREE_TRACKERS), premium: 'Unlimited' },
  {
    feature: 'History shown per tracker',
    free: `Last ${FREE_HISTORY} entries`,
    premium: 'Everything',
  },
  { feature: 'Widgets', free: 'Small', premium: 'All sizes' },
  { feature: 'Reminders', free: 'Yes', premium: 'Yes' },
  { feature: 'Cloud sync, with an account', free: 'Yes', premium: 'Yes' },
  { feature: 'Data export', free: 'Yes', premium: 'Yes' },
];
