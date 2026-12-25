"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { cookies } from "next/headers";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import {
  clearCustomerSupportCookie,
  CUSTOMER_SUPPORT_COOKIE,
  storeCustomerSupportCookie,
} from "@/lib/admin-customer-support";

export type CustomerSupportActionState = { success: boolean; message: string };

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function startCustomerSupport(
  _previous: CustomerSupportActionState,
  form: FormData,
): Promise<CustomerSupportActionState> {
  const customerId = form.get("customerId");
  const rawReason = form.get("reason");
  const reason = typeof rawReason === "string" ? rawReason.trim() : "";
  if (typeof customerId !== "string" || !uuidPattern.test(customerId) ||
      reason.length < 1 || reason.length > 500) {
    return { success: false, message: "Select a customer account and provide a reason of up to 500 characters." };
  }

  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) {
    return { success: false, message: "An active administrator session with MFA is required." };
  }
  const { data: sessionId, error } = await supabase.rpc("admin_start_customer_support", {
    p_customer_id: customerId,
    p_reason: reason,
  });
  if (error || !sessionId) {
    console.error("Unable to start administrator customer support:", error?.code ?? "empty_session");
    if (error?.code === "42501" || error?.code === "P0001") {
      return { success: false, message: "Only an active customer account can enter support mode." };
    }
    return { success: false, message: "Unable to start support mode. Refresh the account and try again." };
  }
  await storeCustomerSupportCookie(sessionId);
  revalidatePath("/admin/customers");
  redirect("/admin/customers/manage");
}

export async function endCustomerSupport() {
  const sessionId = (await cookies()).get(CUSTOMER_SUPPORT_COOKIE)?.value;
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) {
    throw new Error("An active administrator session with MFA is required to exit support mode.");
  }
  if (sessionId && uuidPattern.test(sessionId)) {
    const { error } = await supabase.rpc("admin_end_customer_support", {
      p_support_session_id: sessionId,
    });
    if (error) {
      console.error("Unable to end administrator customer support:", error.code);
      throw new Error("Unable to end support mode.", { cause: error });
    }
  }
  await clearCustomerSupportCookie();
  revalidatePath("/admin/customers");
  redirect("/admin/customers");
}
