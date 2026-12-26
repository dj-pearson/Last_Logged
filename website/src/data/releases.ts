/**
 * Release notes, read from store-listing/whats-new.md: the same text the stores
 * get. A release is a "## 1.2.0" heading, optionally with a date as in
 * "## 1.2.0 (2027-03-01)", followed by a ```text block.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

export interface Release {
  version: string;
  date: Date | null;
  paragraphs: string[];
}

export function parseReleases(markdown: string): Release[] {
  const pattern = /^## (\d+\.\d+(?:\.\d+)?)(?: \((\d{4}-\d{2}-\d{2})\))?\s*\n+```text\n([\s\S]*?)\n```/gm;
  return [...markdown.matchAll(pattern)].map(([, version, date, text]) => ({
    version: version!,
    date: date ? new Date(`${date}T00:00:00Z`) : null,
    paragraphs: text!.split('\n').map((line) => line.trim()).filter(Boolean),
  }));
}

const file = join(process.cwd(), '..', 'store-listing', 'whats-new.md');
export const releases = parseReleases(readFileSync(file, 'utf8'));
if (releases.length === 0) throw new Error(`No releases found in ${file}. See src/data/releases.ts for the format.`);
