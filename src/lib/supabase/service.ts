import "server-only";

import { createClient } from "@supabase/supabase-js";
import type { AdminDatabase } from "./admin-database";
import { getSupabaseConfig } from "./config";

export async function assertSignupDisabled() {
  const { url, publishableKey } = getSupabaseConfig();
  const response = await fetch(new URL("/auth/v1/settings", url), {
    headers: { apikey: publishableKey },
    cache: "no-store",
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error("Unable to verify Auth signup settings.");
  const settings: unknown = await response.json();
  if (!settings || typeof settings !== "object" || !("disable_signup" in settings) ||
      settings.disable_signup !== true || !("external" in settings) ||
      !settings.external || typeof settings.external !== "object" ||
      !("anonymous_users" in settings.external) || settings.external.anonymous_users !== false) {
    throw new Error("Public and anonymous signup must be disabled before sending invitations.");
  }
}

export function createServiceClient() {
  const { url } = getSupabaseConfig();
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key) throw new Error("SUPABASE_SERVICE_ROLE_KEY is required for invitations.");
  return createClient<AdminDatabase>(url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: {
      fetch: (input, init) => fetch(input, { ...init, signal: AbortSignal.timeout(15000) }),
    },
  });
}

export function getActivationUrl() {
  const configured = process.env.PUBLIC_URL;
  if (!configured) throw new Error("PUBLIC_URL is required for invitations.");
  const url = new URL(configured);
  if (url.username || url.password || (url.protocol !== "https:" &&
      !(process.env.NODE_ENV !== "production" && url.protocol === "http:" &&
        (url.hostname === "localhost" || url.hostname === "127.0.0.1")))) {
    throw new Error("PUBLIC_URL must be an HTTPS site URL (or localhost in development).");
  }
  return new URL("/activate", url.origin).href;
}
