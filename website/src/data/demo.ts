/**
 * The example trackers used in every rendering of the app, so the hero, the
 * interval chart and the widgets all tell the same story. Five of them, which is
 * what the free plan holds.
 */
import type { IconName } from '../config/icons';

export interface DemoTracker {
  id: string;
  name: string;
  icon: IconName;
  category: string;
  categoryIcon: IconName;
  days: number;
  every: number;
  /** What RelativeDateTimeFormatter prints for that many days. */
  elapsed: string;
}

export const demo: DemoTracker[] = [
  { id: 'hvac', name: 'HVAC Filter', icon: 'fan', category: 'Home Maintenance', categoryIcon: 'house', days: 97, every: 90, elapsed: '3 months ago' },
  { id: 'gutter', name: 'Gutter Cleaning', icon: 'drop', category: 'Home Maintenance', categoryIcon: 'house', days: 61, every: 180, elapsed: '2 months ago' },
  { id: 'oil', name: 'Oil Change', icon: 'engine', category: 'Car Care', categoryIcon: 'car', days: 71, every: 90, elapsed: '2 months ago' },
  { id: 'haircut', name: 'Haircut', icon: 'scissors', category: 'Personal Care', categoryIcon: 'user', days: 22, every: 42, elapsed: '3 weeks ago' },
  { id: 'flea', name: 'Flea/Tick Treatment', icon: 'paw-print', category: 'Pet Care', categoryIcon: 'paw-print', days: 6, every: 30, elapsed: '6 days ago' },
];

/** The app's own thresholds: due soon from three quarters of the interval, overdue past all of it. */
export function status(tracker: Pick<DemoTracker, 'days' | 'every'>): 'ok' | 'soon' | 'over' {
  const ratio = tracker.days / tracker.every;
  return ratio > 1 ? 'over' : ratio >= 0.75 ? 'soon' : 'ok';
}
