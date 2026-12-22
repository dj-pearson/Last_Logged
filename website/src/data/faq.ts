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
      'No. Everything is stored on your phone and works offline. You only need an account if you want your trackers on more than one device.',
  },
  {
    question: 'Can I use it on both an iPhone and an Android phone?',
    answer: `That\u2019s what the account is for: sign in on both with the same one and your trackers and history sync between them, on the free plan too. ${availability}`,
  },
  {
    question: 'What happens to my data if I stop paying?',
    answer: `Nothing is deleted. You keep every tracker and can go on logging them all. Entries older than the last ${FREE_HISTORY} are hidden until you come back to Premium, and you can\u2019t add a tracker while you have ${FREE_TRACKERS} or more active.`,
  },
  {
    question: 'Can I get my data out?',
    answer:
      'Yes, on either plan. Export Data in Settings gives you a file with your categories, trackers and full log.',
  },
];
