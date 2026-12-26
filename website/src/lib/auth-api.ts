/** The three Supabase Auth calls these pages need. The full client library would be fifty times the size. */
export type Failure = 'expired' | 'limited' | 'weak' | 'same' | 'offline' | 'server';
type Result<T> = { ok: true; data: T } | { ok: false; failure: Failure };

export function authApi(url: string, anonKey: string) {
  async function call<T>(path: string, method: string, body?: object, token?: string): Promise<Result<T>> {
    let response: Response;
    try {
      response = await fetch(`${url}/auth/v1${path}`, {
        method,
        headers: {
          apikey: anonKey,
          'content-type': 'application/json',
          ...(token ? { authorization: `Bearer ${token}` } : {}),
        },
        body: body && JSON.stringify(body),
        referrerPolicy: 'no-referrer',
        credentials: 'omit',
        signal: AbortSignal.timeout(20_000),
      });
    } catch {
      return { ok: false, failure: 'offline' };
    }

    const data = await response.json().catch(() => ({}));
    if (response.ok) return { ok: true, data };

    const code: string = data.error_code ?? '';
    const failure: Failure =
      response.status === 429 ? 'limited'
      : code === 'weak_password' ? 'weak'
      : code === 'same_password' ? 'same'
      : response.status === 401 || response.status === 403 || code === 'otp_expired' ? 'expired'
      : 'server';
    return { ok: false, failure };
  }

  return {
    /** Uses up the emailed token. */
    redeem: (tokenHash: string, type: string) =>
      call<{ access_token?: string }>('/verify', 'POST', { token_hash: tokenHash, type }),
    setPassword: (accessToken: string, password: string) => call('/user', 'PUT', { password }, accessToken),
    /** The browser has no use for the session afterwards. */
    signOut: (accessToken: string) => call('/logout?scope=local', 'POST', undefined, accessToken),
  };
}
