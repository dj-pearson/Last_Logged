import { PASSWORD_MAX_BYTES, passwordRules } from '../lib/password';
import { startAuthPage, submit } from './auth-page';

const { root, link, show, api } = startAuthPage(['recovery']);
const form = root.querySelector('form')!;
const input = form.querySelector<HTMLInputElement>('#password')!;
const reveal = form.querySelector<HTMLInputElement>('#reveal')!;
const button = form.querySelector('button')!;
const output = form.querySelector<HTMLElement>('[role="alert"]')!;

/** Redeeming the link can work while saving the password fails, so a retry has to keep this. */
let accessToken = link.kind === 'session' ? link.accessToken : null;

function checkRules(): boolean {
  let ok = true;
  for (const rule of passwordRules) {
    const met = rule.test(input.value);
    ok &&= met;
    const item = form.querySelector<HTMLElement>(`[data-rule="${rule.id}"]`)!;
    item.classList.toggle('met', met);
    item.querySelector('.state')!.textContent = met ? ', done' : ', still needed';
  }
  return ok;
}

input.addEventListener('input', () => {
  checkRules();
  output.textContent = '';
  input.removeAttribute('aria-invalid');
});
reveal.addEventListener('change', () => (input.type = reveal.checked ? 'text' : 'password'));

form.addEventListener('submit', (event) => {
  event.preventDefault();
  const problem = !checkRules()
    ? 'That password is missing something from the list.'
    : new TextEncoder().encode(input.value).length > PASSWORD_MAX_BYTES
      ? `That\u2019s longer than the ${PASSWORD_MAX_BYTES} characters we can store. Pick a shorter one.`
      : null;
  if (problem) {
    output.textContent = problem;
    input.setAttribute('aria-invalid', 'true');
    input.focus();
    return;
  }

  void submit(button, output, 'Saving\u2026', async () => {
    if (!accessToken && link.kind === 'token') {
      const redeemed = await api!.redeem(link.tokenHash, link.type);
      if (!redeemed.ok) {
        if (redeemed.failure !== 'expired') return redeemed.failure;
        show('expired');
        return null;
      }
      accessToken = redeemed.data.access_token ?? null;
    }
    if (!accessToken) return 'server';

    const saved = await api!.setPassword(accessToken, input.value);
    if (!saved.ok) {
      if (saved.failure !== 'expired') return saved.failure;
      show('expired');
      return null;
    }
    input.value = '';
    void api!.signOut(accessToken);
    accessToken = null;
    show('done');
    return null;
  });
});

if (!api) show('unavailable', false);
else if (link.kind === 'token' || link.kind === 'session') show('form', false);
else show(link.kind === 'expired' ? 'expired' : 'invalid', false);
