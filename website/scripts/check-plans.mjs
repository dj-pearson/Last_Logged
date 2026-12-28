/**
 * Compares the plan facts and starter templates published on the site with the
 * ones compiled into the apps, and fails on any difference.
 */
import { readFileSync } from 'node:fs';
import { categories } from '../src/data/templates.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const problems = [];

function number(source, pattern, label) {
  const match = source.match(pattern);
  if (!match) problems.push(`${label}: not found, update the pattern in check-plans.mjs`);
  return match ? Number(match[1]) : NaN;
}

const site = read('../src/config/site.ts');
const swift = read('../../LastLogged/Utilities/FreeTierLimits.swift');
const kotlin = read('../../android/app/src/main/java/com/pearsonmedia/lastlogged/service/RevenueCatService.kt');

for (const [what, sitePattern, swiftPattern, kotlinPattern] of [
  ['free trackers', /FREE_TRACKERS = (\d+)/, /maxTrackers\s*(?::\s*Int\s*)?=\s*(\d+)/, /MAX_TRACKERS\s*(?::\s*Int\s*)?=\s*(\d+)/],
  ['free history entries', /FREE_HISTORY = (\d+)/, /maxHistoryPerItem\s*(?::\s*Int\s*)?=\s*(\d+)/, /MAX_HISTORY_PER_ITEM\s*(?::\s*Int\s*)?=\s*(\d+)/],
]) {
  const values = {
    website: number(site, sitePattern, `website ${what}`),
    iOS: number(swift, swiftPattern, `iOS ${what}`),
    Android: number(kotlin, kotlinPattern, `Android ${what}`),
  };
  if (new Set(Object.values(values)).size !== 1) {
    problems.push(`${what} differ: ${Object.entries(values).map(([k, v]) => `${k} ${v}`).join(', ')}`);
  }
}

const kept = number(site, /TOMBSTONE_DAYS = (\d+)/, 'website retention');
const purged = number(read('../../edge-functions/src/cleanup.ts'), /TOMBSTONE_RETENTION_DAYS = (\d+)/, 'cleanup retention');
if (kept !== purged) problems.push(`the privacy policy says deleted entries are kept ${kept} days, the cleanup job says ${purged}`);

const templates = (source, pattern) =>
  new Set([...source.matchAll(pattern)].map(([, name, days]) => `${name}, ${days} days`));
const published = new Set(categories.flatMap((c) => c.templates.map((t) => `${t.name}, ${t.days} days`)));
const apps = {
  iOS: templates(
    read('../../LastLogged/Utilities/CategoryTemplates.swift'),
    /item\("[^"]+", String\(localized: "(.*?)", comment: "[^"]*"\), "[^"]*", (\d+)\)/g
  ),
  Android: templates(
    read('../../android/app/src/main/java/com/pearsonmedia/lastlogged/util/CategoryTemplates.kt'),
    /TrackerTemplate\("(.*?)", ".*?", (\d+)\)/g
  ),
};
for (const [app, set] of Object.entries(apps)) {
  const missing = [...published].filter((t) => !set.has(t));
  const extra = [...set].filter((t) => !published.has(t));
  if (missing.length) problems.push(`${app} lacks templates the site lists: ${missing.join('; ')}`);
  if (extra.length) problems.push(`${app} has templates the site doesn't list: ${extra.join('; ')}`);
}

if (problems.length) {
  console.error(`Plans and templates disagree:\n${problems.map((p) => `  - ${p}`).join('\n')}`);
  process.exit(1);
}
console.log('Website, iOS and Android agree on the free limits and starter templates.');
