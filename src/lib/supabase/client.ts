import { createBrowserClient } from "@supabase/ssr";
import type { Database } from "@/types/database.types";
import { getSupabaseConfig, supabaseCookieOptions } from "./config";

export function createClient() {
  const { url, publishableKey } = getSupabaseConfig();

  return createBrowserClient<Database>(url, publishableKey, {
    cookieOptions: supabaseCookieOptions,
  });
}
