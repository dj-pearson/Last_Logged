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
  days: number;
  every: number;
  /** What RelativeDateTimeFormatter prints for that many days. */
  elapsed: string;
}

export const demo: DemoTracker[] = [
  { id: 'hvac', name: 'HVAC Filter', icon: 'fan', category: 'Home Maintenance', days: 97, every: 90, elapsed: '3 months ago' },
  { id: 'gutter', name: 'Gutter Cleaning', icon: 'drop', category: 'Home Maintenance', days: 61, every: 180, elapsed: '2 months ago' },
  { id: 'oil', name: 'Oil Change', icon: 'engine', category: 'Car Care', days: 71, every: 90, elapsed: '2 months ago' },
  { id: 'haircut', name: 'Haircut', icon: 'scissors', category: 'Personal Care', days: 22, every: 42, elapsed: '3 weeks ago' },
  { id: 'flea', name: 'Flea/Tick Treatment', icon: 'paw-print', category: 'Pet Care', days: 6, every: 30, elapsed: '6 days ago' },
];

/** What DueStatus.swift says about it. */
export function dueText({ days, every }: Pick<DemoTracker, 'days' | 'every'>): string {
  const left = every - days;
  if (left < 0) return `${-left} ${left === -1 ? 'day' : 'days'} overdue`;
  return left === 0 ? 'Due today' : left === 1 ? 'Due tomorrow' : `Due in ${left} days`;
}

/** How the Home screen and the widgets order them: the largest share of the interval gone comes first. */
export const byUrgency = [...demo].sort((a, b) => b.days / b.every - a.days / a.every);

/** The app's own thresholds: due soon from three quarters of the interval, overdue once all of it has gone. */
export function status(tracker: Pick<DemoTracker, 'days' | 'every'>): 'ok' | 'soon' | 'over' {
  const ratio = tracker.days / tracker.every;
  return ratio >= 1 ? 'over' : ratio >= 0.75 ? 'soon' : 'ok';
}
