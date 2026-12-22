import type { ServerType } from "@hono/node-server";
import { closeApns } from "./apns.js";
import { captureError, flushCrashReports } from "./crash-reporting.js";
import { log, logError } from "./logger.js";

/** docker stop sends SIGKILL after 10 seconds by default. */
const SHUTDOWN_DEADLINE_MS = 8_000;

interface Job {
  stop(): void | Promise<void>;
}

/** Aborted when the process is told to stop. Long jobs check it between steps. */
export const stopping = new AbortController();

const running = new Set<Promise<void>>();

/** Runs a scheduled job: reports its failure, and keeps shutdown waiting for it. */
export async function runJob(name: string, work: () => Promise<Record<string, unknown>>): Promise<void> {
  log("job_start", { job: name });
  const run = work().then(
    (stats) => log("job_complete", { job: name, ...stats }),
    (err: unknown) => captureError(err, `job:${name}`)
  );
  running.add(run);
  await run;
  running.delete(run);
}

export function installLifecycle(server: ServerType, jobs: Job[]): void {
  let stoppingAlready = false;

  const stop = async (signal: string) => {
    if (stoppingAlready) return;
    stoppingAlready = true;
    log("shutdown_start", { signal });
    setTimeout(() => {
      logError("shutdown_deadline", `still busy after ${SHUTDOWN_DEADLINE_MS} ms`);
      process.exit(1);
    }, SHUTDOWN_DEADLINE_MS).unref();

    stopping.abort();
    await Promise.all(jobs.map((job) => job.stop()));
    // close() stops accepting and resolves once every connection is gone. A
    // connection turns idle when its request is answered, and keep-alive would
    // hold it open for seconds more.
    const closed = new Promise<void>((resolve) => server.close(() => resolve()));
    const sweep = setInterval(() => {
      if ("closeIdleConnections" in server) server.closeIdleConnections();
    }, 50);
    await Promise.all([closed, ...running]);
    clearInterval(sweep);
    await closeApns();
    await flushCrashReports(1_000);
    log("shutdown_complete");
    process.exit(0);
  };
  process.on("SIGTERM", () => void stop("SIGTERM"));
  process.on("SIGINT", () => void stop("SIGINT"));

  process.on("unhandledRejection", (reason) => captureError(reason, "unhandledRejection"));

  // The process is in an unknown state. Say so and let the platform restart it.
  process.on("uncaughtException", (error) => {
    captureError(error, "uncaughtException");
    void flushCrashReports(2_000).finally(() => process.exit(1));
  });
}
