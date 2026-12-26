import { createClient, SupabaseClient } from "@supabase/supabase-js";

// Validated at startup by validate-env.ts — no fallback defaults
const SUPABASE_URL = process.env.SUPABASE_URL!;
const SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY!;

// Long enough to delete an account with 200,000 logs or to export one.
const TIMEOUT_MS = 45_000;

export const supabase: SupabaseClient = createClient(
  SUPABASE_URL,
  SUPABASE_SERVICE_ROLE_KEY,
  {
    auth: {
      autoRefreshToken: false,
      persistSession: false,
    },
    global: {
      // fetch() waits for ever by default. The clients turn an abort into an
      // ordinary error result.
      fetch: (input, init) =>
        fetch(input, {
          ...init,
          signal: init?.signal
            ? AbortSignal.any([init.signal, AbortSignal.timeout(TIMEOUT_MS)])
            : AbortSignal.timeout(TIMEOUT_MS),
        }),
    },
  }
);
