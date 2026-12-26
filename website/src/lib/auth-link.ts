/** What an emailed link turned out to hold by the time it reached this site. */
export type AuthLink =
  /** Our own templates: a one-time token this page redeems. */
  | { kind: 'token'; tokenHash: string; type: string }
  /** Supabase's stock templates: already redeemed by the server, session in the fragment. */
  | { kind: 'session'; accessToken: string }
  /** As above, but only the phone that asked can use the code. The address is confirmed by then. */
  | { kind: 'code' }
  | { kind: 'expired' }
  | { kind: 'invalid' };

export function readLink(search: string, hash: string, allowedTypes: string[]): AuthLink {
  const query = new URLSearchParams(search);
  const fragment = new URLSearchParams(hash.replace(/^#/, ''));
  const get = (name: string) => fragment.get(name) ?? query.get(name);

  // The server followed the link and refused it. Whatever the reason, the answer
  // is a new link, and older servers send no error_code to tell reasons apart.
  if (get('error') || get('error_code')) return { kind: 'expired' };

  const tokenHash = get('token_hash');
  const type = get('type') ?? '';
  if (tokenHash) {
    return /^[\w-]{16,256}$/.test(tokenHash) && allowedTypes.includes(type)
      ? { kind: 'token', tokenHash, type }
      : { kind: 'invalid' };
  }

  const accessToken = fragment.get('access_token');
  if (accessToken) {
    const ok = accessToken.split('.').length === 3 && allowedTypes.includes(type);
    return ok ? { kind: 'session', accessToken } : { kind: 'invalid' };
  }
  return get('code') ? { kind: 'code' } : { kind: 'invalid' };
}
