// Must stay first: it validates the environment before any module below reads it.
import "./bootstrap.js";
import { serve } from "@hono/node-server";
import cron from "node-cron";
import { createApp } from "./app.js";
import { replayBillingEvents } from "./billing-replay.js";
import { runCleanup } from "./cleanup.js";
import { installLifecycle, runJob, stopping } from "./lifecycle.js";
import { log } from "./logger.js";
import { sendReminderDigests } from "./reminder-digest.js";

// UTC regardless of the container, as DEPLOYMENT.md says. The digest runs every
// hour because each user has their own reminder hour and timezone.
const options = { timezone: "Etc/UTC", noOverlap: true };
const jobs = [
  cron.schedule("0 * * * *", () => runJob("reminder_digest", () => sendReminderDigests(stopping.signal)), options),
  cron.schedule("20 * * * *", () => runJob("billing_replay", replayBillingEvents), options),
  cron.schedule("30 3 * * *", () => runJob("cleanup", runCleanup), options),
];

const port = parseInt(process.env.PORT || "3000", 10);
const server = serve({ fetch: createApp().fetch, port }, () => log("server_started", { port }));
installLifecycle(server, jobs);
