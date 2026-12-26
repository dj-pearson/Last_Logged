import { FREE_HISTORY, FREE_TRACKERS, PRICES, availability, usd } from '../config/site';

/** Rendered on the home page and emitted as FAQPage JSON-LD from the same strings. */
export const faq: Array<{ question: string; answer: string }> = [
  {
    question: 'How is this different from a to-do list?',
    answer:
      'A to-do list forgets a job once you tick it off. Last Logged starts counting from that moment, so you can see how long it has been and get a reminder when the interval you chose runs out.',
  },
  {
    question: 'What do I get for free?',
    answer: `Up to ${FREE_TRACKERS} active trackers, the last ${FREE_HISTORY} entries for each one, reminders, the small widget, cloud sync with an account, and data export. Premium removes the tracker and history limits and adds the larger widgets, from ${usd(PRICES.monthly)} a month.`,
  },
  {
    question: 'Do I need an account?',
    answer:
      'No. Everything is stored on your phone, and the app works without one. You only need an account to have your trackers on more than one device.',
  },
  {
    question: 'Does it work without a connection?',
    answer:
      'Yes. Logging, history and reminders all happen on the phone. If you\u2019re signed in, changes you make offline sync the next time you\u2019re connected.',
  },
  {
    question: 'Can I move between an iPhone and an Android phone?',
    answer: `Yes. Sign in with the same account on both and your trackers and history follow you, on the free plan too. Premium belongs to the account, so it carries over as well, but you go on managing a subscription in the store where you bought it. ${availability}`,
  },
  {
    question: 'How do I cancel?',
    answer:
      'In the store you subscribed through: your Apple Account settings, or Subscriptions in Google Play. Do it at least 24 hours before the renewal date. Premium then runs to the end of the period you\u2019ve paid for. Deleting the app or your account doesn\u2019t cancel a subscription.',
  },
  {
    question: 'Can I get a refund?',
    answer:
      'Apple and Google take the payment, so refunds go through them and follow their rules. The support page links to both request forms.',
  },
  {
    question: 'What does the lifetime plan cover?',
    answer: `Everything in Premium, for one payment of ${usd(PRICES.lifetime)} and no renewals. It lasts as long as we offer the app. If you have a subscription when you buy it, cancel that yourself or it keeps renewing.`,
  },
  {
    question: 'What happens to my data if I stop paying?',
    answer: `Nothing is deleted. You keep every tracker and can go on logging them all. Entries older than the last ${FREE_HISTORY} are hidden until you come back to Premium, and you can\u2019t add a tracker while you have ${FREE_TRACKERS} or more active.`,
  },
  {
    question: 'Can I get my data out?',
    answer:
      'Yes, on either plan. Export Data in Settings gives you a file with your categories, trackers and full log, including entries the free plan hides. Either app can import it again, and the iPhone app can also save your history as a spreadsheet.',
  },
];
