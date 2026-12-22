// Must stay first: it validates the environment before any module below reads it.
import "./bootstrap.js";
import { serve } from "@hono/node-server";
import cron from "node-cron";
import { createApp } from "./app.js";
import { log, logError } from "./logger.js";
import { sendReminderDigests } from "./reminder-digest.js";
import { runCleanup } from "./cleanup.js";
import { captureError } from "./crash-reporting.js";

// Schedule daily reminder digest at 8:00 AM
cron.schedule("0 8 * * *", async () => {
  log("cron_digest_start");
  try {
    const stats = await sendReminderDigests();
    log("cron_digest_complete", stats);
  } catch (err) {
    logError("cron_digest_error", err);
  }
});

const port = parseInt(process.env.PORT ?? "3000", 10);

// Schedule weekly cleanup: Sunday 3:00 AM
cron.schedule("0 3 * * 0", async () => {
  log("cron_cleanup_start");
  try {
    const stats = await runCleanup();
    log("cron_cleanup_complete", stats);
  } catch (err) {
    logError("cron_cleanup_error", err);
  }
});

log("server_starting", { port });
log("cron_scheduled", { schedule: "0 8 * * *", job: "reminder_digest" });
log("cron_scheduled", { schedule: "0 3 * * 0", job: "data_cleanup" });

// A rejected promise outside a request would otherwise terminate the process
// silently under Node's default behaviour.
process.on("unhandledRejection", (reason) => {
  captureError(reason, "unhandledRejection");
});

process.on("uncaughtException", (error) => {
  captureError(error, "uncaughtException");
});

serve({
  fetch: createApp().fetch,
  port,
});
