/**
 * The starter trackers built into the app, with their suggested intervals.
 * Source: LastLogged/Utilities/CategoryTemplates.swift. `npm run check:plans`
 * fails if this list and that file disagree.
 */
import type { IconName } from '../config/icons';

export interface Template {
  name: string;
  days: number;
}

export interface Category {
  slug: string;
  name: string;
  icon: IconName;
  intro: string;
  templates: Template[];
}

export const categories: Category[] = [
  {
    slug: 'home',
    name: 'Home Maintenance',
    icon: 'house',
    intro:
      'Most of these are quick jobs. The hard part is remembering whether the last filter went in this spring or the one before.',
    templates: [
      { name: 'HVAC Filter', days: 90 },
      { name: 'Smoke Detector Batteries', days: 180 },
      { name: 'Gutter Cleaning', days: 180 },
      { name: 'Water Heater Flush', days: 365 },
      { name: 'Dryer Vent Cleaning', days: 365 },
    ],
  },
  {
    slug: 'health',
    name: 'Health & Wellness',
    icon: 'heart',
    intro:
      'Reception will ask when you were last seen. Log each visit and you\u2019ll have the date, plus a nudge when it\u2019s time to book again.',
    templates: [
      { name: 'Dental Cleaning', days: 180 },
      { name: 'Annual Physical', days: 365 },
      { name: 'Eye Exam', days: 365 },
      { name: 'Flu Shot', days: 365 },
    ],
  },
  {
    slug: 'car',
    name: 'Car Care',
    icon: 'car',
    intro:
      'Keep the service history in your pocket instead of the glove box. Put the mileage or the shop\u2019s name in the note.',
    templates: [
      { name: 'Oil Change', days: 90 },
      { name: 'Tire Rotation', days: 180 },
      { name: 'Air Filter', days: 365 },
      { name: 'Brake Inspection', days: 365 },
    ],
  },
  {
    slug: 'personal',
    name: 'Personal Care',
    icon: 'user',
    intro:
      'Short cycles are the easiest to lose track of. Six weeks since a haircut feels a lot like three.',
    templates: [
      { name: 'Haircut', days: 42 },
      { name: 'Deep Clean House', days: 30 },
      { name: 'Wash Bedding', days: 14 },
    ],
  },
  {
    slug: 'family',
    name: 'Social & Family',
    icon: 'users',
    intro:
      'Nobody means to go two months without calling. Seeing the number is usually enough to pick up the phone.',
    templates: [
      { name: 'Call Parents', days: 14 },
      { name: 'Call Close Friend', days: 30 },
      { name: 'Date Night', days: 14 },
    ],
  },
  {
    slug: 'pets',
    name: 'Pet Care',
    icon: 'paw-print',
    intro:
      'Monthly doses are easy to miss and easy to double up. Whoever gives the dose logs it, and the date is there to check.',
    templates: [
      { name: 'Flea/Tick Treatment', days: 30 },
      { name: 'Heartworm Medication', days: 30 },
      { name: 'Vet Checkup', days: 365 },
      { name: 'Grooming', days: 60 },
    ],
  },
];

/** Same wording as `intervalText` in the iOS tracker detail screen. */
export function intervalText(days: number): string {
  const units: Array<[number, string]> = [
    [365, 'year'],
    [30, 'month'],
    [7, 'week'],
    [1, 'day'],
  ];
  const [size, unit] = units.find(([n]) => days % n === 0)!;
  const count = days / size;
  return count === 1 ? `Every ${unit}` : `Every ${count} ${unit}s`;
}
