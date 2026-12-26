/** Shared by the two pages an auth email can open. */
import { authApi } from '../lib/auth-api';
import { readLink, type AuthLink } from '../lib/auth-link';

export function startAuthPage(allowedTypes: string[]) {
  const root = document.querySelector<HTMLElement>('[data-auth]')!;
  const heading = root.querySelector('h1')!;
  const { url, key } = root.dataset;

  // Read the link, then get it out of the address bar and the history at once.
  const link: AuthLink = readLink(location.search, location.hash, allowedTypes);
  history.replaceState(null, '', location.pathname);

  function show(state: string, moveFocus = true) {
    for (const section of root.querySelectorAll<HTMLElement>('[data-state]')) {
      const active = section.dataset.state === state;
      section.hidden = !active;
      if (!active) continue;
      heading.textContent = section.dataset.heading!;
      document.title = `${section.dataset.heading}: Last Logged`;
    }
    // Keyboard and screen reader users land on the new message.
    if (moveFocus) heading.focus();
  }

  return { root, link, show, api: url && key ? authApi(url, key) : null };
}

const messages = {
  limited: 'Too many tries in a row. Wait a few minutes, then try again.',
  offline: 'We couldn\u2019t reach the server. Check your connection and try again.',
  server: 'Something went wrong on our side. Try again in a minute.',
  weak: 'That password was refused because it\u2019s too easy to guess. Pick another one.',
  same: 'That\u2019s the password you already have. Pick a different one.',
  expired: '',
};

/** Runs a request with the button busy, and puts any retryable failure next to it. */
export async function submit(
  button: HTMLButtonElement,
  output: HTMLElement,
  busyLabel: string,
  work: () => Promise<keyof typeof messages | null>
): Promise<void> {
  const label = button.textContent;
  button.disabled = true;
  button.textContent = busyLabel;
  output.textContent = '';
  const failure = await work();
  button.disabled = false;
  button.textContent = label;
  if (failure) {
    output.textContent = messages[failure];
    button.focus();
  }
}
