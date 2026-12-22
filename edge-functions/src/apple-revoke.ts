import crypto from "node:crypto";
import type { Context } from "hono";
import { log, logWarn } from "./logger.js";
import { readP8Key } from "./p8-key.js";

const APPLE = "https://appleid.apple.com";
/** For both calls together. The apps wait 60 seconds for the whole deletion. */
const TIMEOUT_MS = 8_000;
const MAX_CODE_LENGTH = 2_048;

interface AppleConfig {
  teamId: string;
  keyId: string;
  clientId: string;
  key: string;
}

/**
 * The Sign in with Apple settings, or null when they are not filled in. Throws
 * when they are filled in but unusable. The team and the app are the ones push
 * already uses, unless they are set separately.
 */
export function appleSignInConfig(): AppleConfig | null {
  const keyId = process.env.APPLE_SIGN_IN_KEY_ID;
  const content = process.env.APPLE_SIGN_IN_KEY_CONTENT;
  if (!keyId && !content) return null;
  if (!keyId) throw new Error("APPLE_SIGN_IN_KEY_ID is missing");
  if (!content) throw new Error("APPLE_SIGN_IN_KEY_CONTENT is missing");

  const teamId = process.env.APPLE_SIGN_IN_TEAM_ID || process.env.APNS_TEAM_ID;
  if (!teamId) throw new Error("APPLE_SIGN_IN_TEAM_ID is missing");
  const clientId =
    process.env.APPLE_SIGN_IN_CLIENT_ID || process.env.APNS_BUNDLE_ID || "com.pearsonmedia.lastlogged";
  return { teamId, keyId, clientId, key: readP8Key(content) };
}

/**
 * The JWT that Apple takes as a client secret.
 * https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret
 */
function clientSecret({ teamId, keyId, clientId, key }: AppleConfig): string {
  const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const unsigned = [
    encode({ alg: "ES256", kid: keyId }),
    encode({ iss: teamId, iat: now, exp: now + 300, aud: APPLE, sub: clientId }),
  ].join(".");
  // JWT wants the raw r and s values, not the DER that Node signs by default.
  const signature = crypto.sign("sha256", Buffer.from(unsigned), { key, dsaEncoding: "ieee-p1363" });
  return `${unsigned}.${signature.toString("base64url")}`;
}

/** Posts a form to Apple. A failure carries only Apple's short error code. */
async function post(path: string, form: Record<string, string>, signal: AbortSignal): Promise<string> {
  const response = await fetch(`${APPLE}${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(form).toString(),
    signal,
  });
  const text = await response.text();
  if (response.ok) return text;

  const code = /"error"\s*:\s*"([a-z_]{1,40})"/.exec(text)?.[1] ?? "no error code";
  throw new Error(`${path} answered ${response.status} (${code})`);
}

/**
 * The authorization code in the optional JSON body, or null. Nothing about the
 * body may stop a deletion, so anything unexpected counts as no code.
 */
export async function readAppleCode(c: Context): Promise<string | null> {
  try {
    const body = (await c.req.json()) as { apple_authorization_code?: unknown } | null;
    const code = body?.apple_authorization_code;
    return typeof code === "string" && code !== "" && code.length <= MAX_CODE_LENGTH ? code : null;
  } catch {
    return null;
  }
}

/**
 * Ends the user's Sign in with Apple authorization: exchanges the code from the
 * app for a refresh token, then revokes that token.
 * https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens
 *
 * Never throws. Without it the account is gone all the same; Apple just keeps
 * listing the app under the person's Apple Account until they remove it there.
 * The code, the tokens and the secret are never logged.
 */
export async function revokeAppleToken(code: string, c: Context): Promise<void> {
  try {
    const config = appleSignInConfig();
    if (!config) {
      logWarn("apple_revoke_skipped", { reason: "not_configured" }, c);
      return;
    }
    const credentials = { client_id: config.clientId, client_secret: clientSecret(config) };
    const signal = AbortSignal.timeout(TIMEOUT_MS);

    const answer = await post(
      "/auth/token",
      { ...credentials, code, grant_type: "authorization_code" },
      signal
    );
    const token = refreshToken(answer);
    await post("/auth/revoke", { ...credentials, token, token_type_hint: "refresh_token" }, signal);
    log("apple_token_revoked", {}, c);
  } catch (err) {
    logWarn("apple_revoke_failed", { reason: err instanceof Error ? err.message : "unknown" }, c);
  }
}

/** Parsed apart from the rest because a JSON error message quotes its input. */
function refreshToken(answer: string): string {
  let token: unknown;
  try {
    token = (JSON.parse(answer) as { refresh_token?: unknown } | null)?.refresh_token;
  } catch {
    token = undefined;
  }
  if (typeof token !== "string" || token === "") throw new Error("/auth/token sent no refresh token");
  return token;
}
