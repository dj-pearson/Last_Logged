# Data file

The JSON export both apps write and read, version 1. The server's `/export-data` uses the same three lists.
[`LastLoggedTests/data-file-sample.json`](../LastLoggedTests/data-file-sample.json) is a complete example, and both apps' tests import it.

UTF-8, one object. Key order and whitespace don't matter. The file is named `lastlogged-export-YYYY-MM-DD.json`, with the UTC date.

## Values

- **Ids** are UUIDs, written in lowercase and read in either case.
- **Times** are written as UTC with milliseconds: `2026-06-12T17:45:00.250Z`. Readers also take any number of fraction digits, or none, and
  an offset such as `+02:00`, and round to the millisecond.
- **Required** fields must be there and have the right type, or the whole file is refused.
- *Optional* fields may be absent or null. The table says which one is written.

## Top level

| Key | Type | |
|---|---|---|
| `schemaVersion` | integer | Always written, `1`. Optional when reading: absent means 1. |
| `exportedAt` | time | Always written. Optional when reading. |
| `platform` | string | `ios`, `android` or `server`. Optional when reading, and only informative. |
| `categories` | list | Required. |
| `trackerItems` | list | Required. Archived trackers are included. |
| `completionLogs` | list | Required. Everything, including entries the free plan hides. |

Deleted rows are never written. Unknown keys are ignored, at every level.

## categories

| Key | Type | |
|---|---|---|
| `id` | id | Required |
| `name` | string | Required |
| `iconName` | string | Required. SF Symbol name, as in the database. |
| `colorHex` | string | Required. `#RRGGBB`. |
| `sortOrder` | integer | Required |
| `isDefault` | boolean | Required |

## trackerItems

| Key | Type | |
|---|---|---|
| `id` | id | Required |
| `name` | string | Required |
| `categoryId` | id | Required |
| `iconName` | string | Required |
| `sortOrder` | integer | Required |
| `isArchived` | boolean | Required |
| `createdAt` | time | Required |
| `updatedAt` | time | Always written. Optional when reading. The user's last edit. |
| `reminderIntervalDays` | integer | Always written, null for no reminder. Optional when reading. |
| `lastCompletedAt` | time | Left out when there are no logs. Ignored when importing: the logs decide. |

## completionLogs

| Key | Type | |
|---|---|---|
| `id` | id | Required |
| `trackerItemId` | id | Required |
| `completedAt` | time | Required |
| `notes` | string | Left out when empty. Optional when reading. |

## Importing

An import adds what's missing and never deletes. It succeeds whole or changes nothing.

1. A `schemaVersion` above 1 is refused with "made by a newer version", before anything else is read. Any other problem is "not an export".
2. **Ids.** Without an account, new rows keep the file's ids. With one, a new row gets an id made from the account and the file's id, because
   the server refuses an id that belongs to someone else. Join the auth user id and the file's id, both lowercase with hyphens and nothing
   between them; take the first 16 bytes of the SHA-256; set the high four bits of byte 6 to `1000` and the high two bits of byte 8 to `10`.
   User `11111111-2222-4333-8444-555555555555` and id `0b6f0f5a-1c1e-4b52-9a43-2f1d5a7c0101` give `7c5f8634-f5be-8014-b68c-a8399dbb477b`.
3. A row is *known* when the device has its file id or its derived id, deleted rows included.
4. **Categories**, by `sortOrder`: a live known one is used as it is, then a live one with the same name (trimmed, any case). Otherwise a
   deleted known one comes back with the file's name, or a new one is added. New and returning ones go last. An unusable color becomes `#1A8A7A`.
5. **Trackers**, by `sortOrder`: a live known one takes the file's name, category, interval and icon only when the file's `updatedAt` is newer,
   and isn't counted. A deleted known one comes back. Anything else is added. A tracker whose category isn't in the file goes to the first category.
6. **Limits.** Names and notes are cleaned like typed text; a row left without a name is skipped, and so are its logs. An interval above 3650
   becomes 3650, and one below 1 becomes no reminder. An icon name that's empty or over 100 characters becomes `checkmark.circle`.
7. **Free plan.** Active trackers that don't fit under the limit are added as archived, and the user is told how many.
8. **Logs** of a skipped or unknown tracker are skipped, and so are live known ones. A deleted known one comes back.
9. Every row added or changed counts as edited now, so it syncs. `lastCompletedAt` is worked out from the logs.
