/**
 * Hands the link to the app on a click. The tracker id goes straight from the
 * address to the app: it's never written into the page or sent anywhere.
 */
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

document.querySelector('[data-open-app]')!.addEventListener('click', (event) => {
  const [first, id] = location.pathname.split('/').filter(Boolean);
  if ((first !== 'tracker' && first !== 'share') || !uuid.test(id ?? '')) return;
  event.preventDefault();
  location.href = `lastlogged://tracker/${id}`;
});
