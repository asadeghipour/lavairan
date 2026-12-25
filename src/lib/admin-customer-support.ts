import "server-only";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import { createClient } from "@/lib/supabase/server";

export const CUSTOMER_SUPPORT_COOKIE = "lavairan-admin-customer-support";
const supportCookiePath = "/admin/customers";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type CustomerSupportSession =
  AdminDatabase["public"]["Functions"]["admin_get_customer_support"]["Returns"][number];

export async function storeCustomerSupportCookie(sessionId: string) {
  const cookieStore = await cookies();
  cookieStore.set(CUSTOMER_SUPPORT_COOKIE, sessionId, {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "strict",
    path: supportCookiePath,
    maxAge: 30 * 60,
  });
}

export async function clearCustomerSupportCookie() {
  const cookieStore = await cookies();
  cookieStore.set(CUSTOMER_SUPPORT_COOKIE, "", {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "strict",
    path: supportCookiePath,
    maxAge: 0,
  });
}

export async function readCustomerSupportSession(
  supabase: SupabaseClient<AdminDatabase>,
  sessionId: string,
) {
  if (!uuidPattern.test(sessionId)) return null;
  const { data, error } = await supabase.rpc("admin_get_customer_support", {
    p_support_session_id: sessionId,
  });
  if (error) {
    console.error("Unable to verify administrator customer support session:", error.code);
    throw new Error("Unable to verify administrator support mode.", { cause: error });
  }
  return data[0] ?? null;
}

export async function getCustomerSupportContext() {
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  if (claimsError || !claims?.claims.sub) return null;
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (adminError || !admin) return null;
  const sessionId = (await cookies()).get(CUSTOMER_SUPPORT_COOKIE)?.value;
  if (!sessionId) return null;
  const session = await readCustomerSupportSession(supabase, sessionId);
  if (!session) return null;
  return { supabase, session, sessionId, adminId: claims.claims.sub };
}

export async function requireCustomerSupportContext() {
  const context = await getCustomerSupportContext();
  if (!context) redirect("/admin/customers");
  return context;
}
