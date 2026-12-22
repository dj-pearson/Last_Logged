import { appleSignInConfig } from "./apple-revoke.js";
import { loadApnsKey } from "./apns.js";

/** A value copied from .env.example and never filled in. */
export function isPlaceholder(value: string): boolean {
  return /^(your-|YOUR_|BASE64_)/.test(value) || value.includes("YOUR_KEY_HERE");
}

function isMissing(key: string): boolean {
  const value = process.env[key];
  return !value || isPlaceholder(value);
}

/**
 * Checks the environment before anything else runs. Exits with every problem at
 * once, so a wrong deployment fails its first start instead of its first use.
 */
export function validateRequiredEnv(): void {
  const required: { key: string; description: string }[] = [
    { key: "SUPABASE_URL", description: "Supabase project URL" },
    { key: "SUPABASE_SERVICE_ROLE_KEY", description: "Supabase service role key" },
    {
      key: "REVENUECAT_WEBHOOK_AUTH",
      description:
        "Authorization header value set on the RevenueCat webhook (was REVENUECAT_WEBHOOK_SECRET)",
    },
    { key: "APNS_KEY_ID", description: "APNs auth key ID" },
    { key: "APNS_TEAM_ID", description: "Apple Developer Team ID" },
  ];

  const problems = required
    .filter(({ key }) => isMissing(key))
    .map(({ key, description }) => `${key}: missing. ${description}`);

  try {
    loadApnsKey();
  } catch (err) {
    problems.push(
      "APNS_KEY_CONTENT / APNS_KEY_PATH: no usable APNs key. Set APNS_KEY_CONTENT to the base64 of " +
        `the .p8 file, or APNS_KEY_PATH to a readable file (${err instanceof Error ? err.message : err})`
    );
  }

  // No default: the wrong one sends every push to the wrong Apple server.
  if (process.env.APNS_PRODUCTION !== "true" && process.env.APNS_PRODUCTION !== "false") {
    problems.push(
      'APNS_PRODUCTION: must be "true" (App Store and TestFlight builds) or "false" (builds run from Xcode)'
    );
  }

  const proxies = process.env.TRUSTED_PROXY_COUNT;
  if (proxies && !/^\d$/.test(proxies)) {
    problems.push("TRUSTED_PROXY_COUNT: must be a number from 0 to 9");
  }

  if (problems.length > 0) {
    console.error(`\n[FATAL] The environment is not usable:\n${problems.map((p) => `  ${p}`).join("\n")}\n`);
    process.exit(1);
  }

  warnOptionalEnv();
  console.log("[startup] All required environment variables validated.");
}

/**
 * Variables the server can boot without, but whose absence disables something.
 * Warn rather than fail: an iOS-only deployment is a legitimate configuration.
 */
function warnOptionalEnv(): void {
  const fcmKeys = ["FCM_PROJECT_ID", "FCM_CLIENT_EMAIL", "FCM_PRIVATE_KEY"];
  const missingFcm = fcmKeys.filter(isMissing);

  if (process.env.REVENUECAT_ALLOW_SANDBOX === "true") {
    console.warn(
      "[startup] REVENUECAT_ALLOW_SANDBOX is on: free test purchases grant real tiers. " +
        "Turn it off in production."
    );
  }

  if (missingFcm.length === fcmKeys.length) {
    console.warn(
      "[startup] FCM is not configured — Android devices will be SKIPPED by the " +
        "reminder digest. Set FCM_PROJECT_ID, FCM_CLIENT_EMAIL, and FCM_PRIVATE_KEY."
    );
  } else if (missingFcm.length > 0) {
    console.warn(
      `[startup] FCM is partially configured; missing: ${missingFcm.join(", ")}. ` +
        "Android pushes will fail until all three are set."
    );
  }

  const consequence =
    "Accounts are still deleted, but Sign in with Apple is not revoked, which App Review asks for.";
  try {
    if (!appleSignInConfig()) {
      console.warn(`[startup] APPLE_SIGN_IN_KEY_ID and APPLE_SIGN_IN_KEY_CONTENT are not set. ${consequence}`);
    }
  } catch (err) {
    console.warn(
      `[startup] Sign in with Apple is set up wrong: ${err instanceof Error ? err.message : err}. ${consequence}`
    );
  }

  if (isMissing("CRON_SECRET")) {
    console.warn(
      "[startup] CRON_SECRET is not set. The scheduled jobs run, but /send-reminder-digest and " +
        "/cleanup-old-data refuse every call."
    );
  }
}
