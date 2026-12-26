export interface OverdueItem {
  name: string;
  /** Null when the tracker was never logged. */
  daysSinceCompletion: number | null;
}

/** The digest wording, shared by APNs and FCM. */
export function digestMessage(items: OverdueItem[], total = items.length): { title: string; body: string } {
  if (total === 1) {
    const { name, daysSinceCompletion: days } = items[0];
    return {
      title: "Last Logged Reminder",
      body:
        days === null
          ? `You haven't logged ${name} yet. Time to log it!`
          : `It's been ${days} day${days === 1 ? "" : "s"} since your last ${name}. Time to log it!`,
    };
  }

  const named = items.slice(0, 5);
  const list = named
    .map((i) => `${i.name} (${i.daysSinceCompletion === null ? "never" : `${i.daysSinceCompletion}d`})`)
    .join(", ");
  return {
    title: `${total} Overdue Items`,
    body: `You have overdue items: ${list}${total > named.length ? "..." : ""}`,
  };
}

/** A phone that was off gets the digest late, but not the day after. */
export const DIGEST_TTL_SECONDS = 12 * 60 * 60;
