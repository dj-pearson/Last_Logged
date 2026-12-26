/**
 * Where the password reset and email confirmation pages send their requests.
 *
 *   PUBLIC_SUPABASE_URL       the same address the apps use, without /auth/v1
 *   PUBLIC_SUPABASE_ANON_KEY  the public (anon) key the apps use
 *
 * Both end up in the published page, which is what they're for. A local build
 * without them shows a "not available" message; a production deploy fails.
 */
import { existsSync } from 'node:fs';

// astro.config.mjs reads this before Astro has loaded .env.
if (existsSync('.env')) process.loadEnvFile('.env');

export interface AuthServer {
  url: string;
  anonKey: string;
}

function roleOf(key: string): string | null {
  const payload = key.split('.')[1];
  if (!payload) return null;
  try {
    return JSON.parse(Buffer.from(payload, 'base64url').toString()).role ?? null;
  } catch {
    return null;
  }
}

function read(): AuthServer | null {
  const url = (process.env.PUBLIC_SUPABASE_URL ?? '').trim().replace(/\/+$/, '');
  const anonKey = (process.env.PUBLIC_SUPABASE_ANON_KEY ?? '').trim();

  if (url === '' || anonKey === '') {
    const message =
      'PUBLIC_SUPABASE_URL and PUBLIC_SUPABASE_ANON_KEY are not both set: nobody can reset a password or confirm an email address with this build.';
    // The flag the production deploy already sets. See app-association.ts.
    if (process.env.REQUIRE_APP_LINKS === 'true') throw new Error(message);
    console.warn(`[auth-server] ${message}`);
    return null;
  }

  const { protocol, hostname, pathname } = new URL(url);
  if (protocol !== 'https:' && hostname !== '127.0.0.1' && hostname !== 'localhost') {
    throw new Error('PUBLIC_SUPABASE_URL must start with https://');
  }
  if (pathname !== '/') {
    throw new Error(`PUBLIC_SUPABASE_URL must be the bare address of the server (got the path "${pathname}").`);
  }
  if (anonKey.startsWith('sb_secret_') || roleOf(anonKey) === 'service_role') {
    throw new Error('PUBLIC_SUPABASE_ANON_KEY holds a secret key. This value is published: use the anon key.');
  }
  return { url, anonKey };
}

export const authServer = read();
