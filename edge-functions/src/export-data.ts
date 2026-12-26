import { Hono } from "hono";
import { supabase } from "./supabase.js";
import { log, logError } from "./logger.js";
import { authenticateUser } from "./user-auth.js";
import { buildCsvArchive, ExportDocument } from "./export-csv.js";

export const exportData = new Hono();

/**
 * Everything held about the caller, for data access requests. The apps export
 * their local database themselves; see edge-functions/README.md.
 *
 * ?format=json (default)  the document built by export_user_data()
 * ?format=csv             a zip with one CSV file per table
 */
exportData.post("/export-data", async (c) => {
  const auth = await authenticateUser(c);
  if ("response" in auth) return auth.response;
  if ("gone" in auth) return c.json({ error: "Account not found" }, 404);

  const format = c.req.query("format") ?? "json";
  if (format !== "json" && format !== "csv") {
    return c.json({ error: "Invalid format. Use 'json' or 'csv'." }, 400);
  }

  const { data, error } = await supabase.rpc("export_user_data", { p_auth_id: auth.user.id });
  if (error) {
    logError("export_failed", error.message, { code: error.code }, c);
    return c.json({ error: "Export failed. Please try again." }, 500);
  }
  if (!data) {
    // Signed in but without a profile, which the sign-up trigger rules out.
    logError("export_profile_missing", "No profile for the auth user", { authId: auth.user.id }, c);
    return c.json({ error: "Export failed. Please try again." }, 500);
  }

  const document = data as ExportDocument;
  const name = `lastlogged-export-${document.exportedAt.slice(0, 10)}`;
  log("export_success", { authId: auth.user.id, format, logs: document.completionLogs.length }, c);

  c.header("Cache-Control", "no-store");
  if (format === "csv") {
    return c.body(buildCsvArchive(document), 200, {
      "Content-Type": "application/zip",
      "Content-Disposition": `attachment; filename="${name}.zip"`,
    });
  }
  c.header("Content-Disposition", `attachment; filename="${name}.json"`);
  return c.json(document);
});
