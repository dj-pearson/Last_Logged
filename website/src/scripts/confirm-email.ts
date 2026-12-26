import { startAuthPage, submit } from './auth-page';

const { root, link, show, api } = startAuthPage(['signup', 'email', 'email_change']);
const button = root.querySelector('button')!;
const output = root.querySelector<HTMLElement>('[role="alert"]')!;

// The token is redeemed on a click, not on load: mail scanners open links, and
// a link works only once.
button.addEventListener('click', () => {
  if (link.kind !== 'token') return;
  void submit(button, output, 'Confirming\u2026', async () => {
    const redeemed = await api!.redeem(link.tokenHash, link.type);
    if (!redeemed.ok) {
      if (redeemed.failure !== 'expired') return redeemed.failure;
      show('expired');
      return null;
    }
    if (redeemed.data.access_token) void api!.signOut(redeemed.data.access_token);
    show('done');
    return null;
  });
});

if (link.kind === 'session' || link.kind === 'code') show('done', false);
else if (link.kind === 'expired') show('expired', false);
else if (link.kind === 'invalid') show('invalid', false);
else show(api ? 'confirm' : 'unavailable', false);
