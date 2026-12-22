import { supabase } from "./supabase.js";

/**
 * Applies the stored RevenueCat events that arrived before we knew whose they
 * were and that match an account by now. The rules, and what makes it safe to
 * repeat, are in the SQL function.
 */
export async function replayBillingEvents(): Promise<{ applied: number }> {
  const { data, error } = await supabase.rpc("replay_unmatched_billing_events");
  if (error) throw new Error(`replay_unmatched_billing_events: ${error.message}`);
  return { applied: Number(data) };
}
