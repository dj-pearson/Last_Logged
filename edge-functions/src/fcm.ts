import crypto from "node:crypto";
import { logWarn } from "./logger.js";
import { DIGEST_TTL_SECONDS, digestMessage, OverdueItem } from "./digest-message.js";

/**
 * Firebase Cloud Messaging HTTP v1 sender.
 *
 * The Android app registers FCM tokens through `PushTokenService`, but before
 * this module existed the reminder digest pushed every `user_devices` row —
 * Android included — through APNs, so Android users could never receive a
 * digest. Credentials come from a Firebase service account.
 *
 * Auth is a self-signed JWT exchanged for an OAuth access token, which avoids
 * pulling in googleapis just to mint one bearer token an hour.
 */

const FCM_PROJECT_ID = process.env.FCM_PROJECT_ID;
const FCM_CLIENT_EMAIL = process.env.FCM_CLIENT_EMAIL;

/**
 * Accepts either a literal PEM (with real newlines) or the `\n`-escaped form
 * that survives being pasted into a CI secret or .env file.
 */
function resolvePrivateKey(): string | undefined {
  const raw = process.env.FCM_PRIVATE_KEY;
  if (!raw) return undefined;
  return raw.includes("\\n") ? raw.replace(/\\n/g, "\n") : raw;
}

const TOKEN_URL = "https://oauth2.googleapis.com/token";
const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

export function isFcmConfigured(): boolean {
  return Boolean(FCM_PROJECT_ID && FCM_CLIENT_EMAIL && resolvePrivateKey());
}

function base64url(input: Buffer | string): string {
  return Buffer.from(input)
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

interface CachedToken {
  value: string;
  expiresAt: number;
}

let cachedToken: CachedToken | null = null;

/** fetch() has no timeout of its own, and one stuck call would hold up a run. */
const REQUEST_TIMEOUT_MS = 10_000;

/** Refresh a minute early so a token never expires mid-flight. */
const TOKEN_EXPIRY_SKEW_MS = 60_000;

async function getAccessToken(): Promise<string> {
  if (cachedToken && Date.now() < cachedToken.expiresAt - TOKEN_EXPIRY_SKEW_MS) {
    return cachedToken.value;
  }

  const privateKey = resolvePrivateKey();
  if (!FCM_PROJECT_ID || !FCM_CLIENT_EMAIL || !privateKey) {
    throw new Error("FCM is not configured");
  }

  const now = Math.floor(Date.now() / 1000);
  const header = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64url(
    JSON.stringify({
      iss: FCM_CLIENT_EMAIL,
      scope: SCOPE,
      aud: TOKEN_URL,
      iat: now,
      exp: now + 3600,
    })
  );

  const signer = crypto.createSign("RSA-SHA256");
  signer.update(`${header}.${claims}`);
  const signature = base64url(signer.sign(privateKey));
  const assertion = `${header}.${claims}.${signature}`;

  const response = await fetch(TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
    signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
  });

  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`FCM token exchange failed (${response.status}): ${detail}`);
  }

  const body = (await response.json()) as {
    access_token: string;
    expires_in: number;
  };

  cachedToken = {
    value: body.access_token,
    expiresAt: Date.now() + body.expires_in * 1000,
  };

  return cachedToken.value;
}

/** Exposed for tests — forces the next send to re-mint a token. */
export function resetFcmTokenCache(): void {
  cachedToken = null;
}

export interface PushResult {
  ok: boolean;
  /** The token is dead — delete the user_devices row rather than retrying. */
  unregistered: boolean;
  error?: string;
}

export interface PushPayload {
  title: string;
  body: string;
  /** Merged into FCM `data`; values must be strings per the FCM v1 schema. */
  data?: Record<string, string>;
}

/**
 * FCM reports a dead token as UNREGISTERED (uninstalled or rotated), usually
 * with a 404. INVALID_ARGUMENT covers a malformed token but also a malformed
 * message, so it counts only when the text blames the token. Otherwise one bad
 * payload would delete every Android device.
 */
function isUnregistered(status: number, payload: unknown): boolean {
  if (status === 404) return true;

  const error = (payload as {
    error?: { status?: string; message?: string; details?: { errorCode?: string }[] };
  })?.error;
  if (!error) return false;

  const codes = [error.status, ...(Array.isArray(error.details) ? error.details.map((d) => d?.errorCode) : [])];
  if (codes.includes("UNREGISTERED")) return true;
  return status === 400 && codes.includes("INVALID_ARGUMENT") && /registration token/i.test(error.message ?? "");
}

export async function sendFcmNotification(
  deviceToken: string,
  payload: PushPayload
): Promise<PushResult> {
  if (!isFcmConfigured()) {
    logWarn("fcm_not_configured", { reason: "missing FCM_* env vars" });
    return { ok: false, unregistered: false, error: "FCM is not configured" };
  }

  try {
    const accessToken = await getAccessToken();
    const response = await fetch(
      `https://fcm.googleapis.com/v1/projects/${FCM_PROJECT_ID}/messages:send`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          message: {
            token: deviceToken,
            notification: { title: payload.title, body: payload.body },
            data: payload.data,
            android: {
              priority: "high",
              ttl: `${DIGEST_TTL_SECONDS}s`,
              notification: {
                // Must match the channel created by NotificationService.kt and
                // declared in AndroidManifest as the FCM default channel.
                channel_id: "tracker_reminders",
              },
            },
          },
        }),
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      }
    );
    const raw = await response.text();
    if (response.ok) return { ok: true, unregistered: false };

    return {
      ok: false,
      unregistered: isUnregistered(response.status, parseJson(raw)),
      error: `FCM send failed (${response.status}): ${raw.slice(0, 500)}`,
    };
  } catch (err) {
    // Token exchange, network or timeout. None of them says anything about the
    // device, so it stays.
    return { ok: false, unregistered: false, error: err instanceof Error ? err.message : String(err) };
  }
}

function parseJson(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}

export function buildDigestPayload(items: OverdueItem[], total = items.length): PushPayload {
  return { ...digestMessage(items, total), data: { type: "reminder_digest" } };
}
