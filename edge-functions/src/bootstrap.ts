import { initCrashReporting } from "./crash-reporting.js";
import { validateRequiredEnv } from "./validate-env.js";

// Imported for its side effects, first, by index.ts. ES modules are evaluated in
// import order, so this runs before supabase.ts calls createClient(), which
// would otherwise throw its own unhelpful error on a missing SUPABASE_URL.
initCrashReporting();
validateRequiredEnv();
