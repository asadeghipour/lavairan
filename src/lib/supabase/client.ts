import { createBrowserClient } from "@supabase/ssr";
import type { Database } from "@/types/database.types";
import { getSupabaseConfig, supabaseCookieOptions } from "./config";

export function createClient<T = Database>() {
  const { url, publishableKey } = getSupabaseConfig();

  return createBrowserClient<T>(url, publishableKey, {
    cookieOptions: supabaseCookieOptions,
  });
}
