import { strToU8, zipSync } from "fflate";

type Row = Record<string, unknown>;

/** What export_user_data() returns. */
export interface ExportDocument {
  schemaVersion: number;
  exportedAt: string;
  platform: string;
  profile: Row;
  categories: Row[];
  trackerItems: Row[];
  completionLogs: Row[];
  devices: Row[];
  purchases: Row[];
  activity: Row[];
}

// Listed rather than read from the first row, so that an empty table still gets
// its header and the order never depends on the data.
const TABLES = {
  profile: [
    "id", "email", "displayName", "subscriptionTier", "agreedToTermsAt",
    "timezone", "reminderHour", "remindersEnabled", "createdAt",
  ],
  categories: ["id", "name", "iconName", "colorHex", "sortOrder", "isDefault"],
  trackerItems: [
    "id", "name", "categoryId", "iconName", "sortOrder", "isArchived",
    "createdAt", "updatedAt", "reminderIntervalDays", "lastCompletedAt",
  ],
  completionLogs: ["id", "trackerItemId", "completedAt", "notes"],
  devices: ["id", "platform", "deviceName", "pushToken", "lastSeenAt", "createdAt"],
  purchases: ["storeTransactionId", "isLifetime", "isActive", "expiresAt", "lastEventAt"],
  activity: ["action", "resourceType", "resourceId", "details", "createdAt"],
} as const satisfies Partial<Record<keyof ExportDocument, readonly string[]>>;

export function csvCell(value: unknown): string {
  if (value === null || value === undefined) return "";
  let text = typeof value === "object" ? JSON.stringify(value) : String(value);
  // A spreadsheet runs a cell that starts like this as a formula. The leading
  // apostrophe is the usual way to say "text". Real numbers stay numbers.
  if (typeof value === "string" && /^[=+\-@\t\r\n]/.test(text)) text = `'${text}`;
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

/** RFC 4180: CRLF line ends, header row, quotes doubled. */
export function toCsv(columns: readonly string[], rows: Row[]): string {
  return [columns, ...rows.map((row) => columns.map((column) => row[column]))]
    .map((cells) => `${cells.map(csvCell).join(",")}\r\n`)
    .join("");
}

export function buildCsvArchive(document: ExportDocument): Uint8Array<ArrayBuffer> {
  const files: Record<string, Uint8Array> = {};
  for (const [table, columns] of Object.entries(TABLES)) {
    const content = document[table as keyof typeof TABLES];
    // Excel reads a CSV as UTF-8 only when it starts with a byte order mark.
    files[`${table}.csv`] = strToU8(`\u{FEFF}${toCsv(columns, Array.isArray(content) ? content : [content])}`);
  }
  return new Uint8Array(zipSync(files));
}
