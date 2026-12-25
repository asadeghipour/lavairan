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
export type CustomerLifecycleActionState = { success: boolean; message: string };

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const lifecycleResourceTypes = ["business", "business_listing", "event", "advertisement"] as const;
const lifecycleModes = [
  "account-suspend",
  "account-reactivate",
  "content-suspend",
  "content-reactivate",
  "complimentary-grant",
  "payment-flag",
  "payment-resolve",
] as const;

function requiredText(form: FormData, key: string, maximum = 500): string | null {
  const value = form.get(key);
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed.length > 0 && trimmed.length <= maximum ? trimmed : null;
}

async function getLifecycleAdminClient() {
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) return null;
  return supabase;
}

function lifecycleErrorMessage(code: string | undefined): string {
  if (code === "P0001") {
    return "An active administrator session with MFA is required.";
  }
  if (code === "42501") {
    return "The selected customer's account or content status prevents this change.";
  }
  if (code === "P0003" || code === "23505") {
    return "The requested change conflicts with current advertising eligibility or capacity.";
  }
  if (code === "P0002") return "The customer record or payment item is no longer available.";
  return "Unable to apply this lifecycle change. Refresh the customer account and try again.";
}

export async function administerCustomerLifecycle(
  _previous: CustomerLifecycleActionState,
  form: FormData,
): Promise<CustomerLifecycleActionState> {
  const mode = form.get("mode");
  const customerId = form.get("customerId");
  const reason = requiredText(form, "reason");
  if (typeof mode !== "string" || !lifecycleModes.includes(mode as (typeof lifecycleModes)[number]) ||
      typeof customerId !== "string" || !uuidPattern.test(customerId) || !reason) {
    return { success: false, message: "Provide a valid customer and a reason of 1–500 characters." };
  }
  const supabase = await getLifecycleAdminClient();
  if (!supabase) {
    return { success: false, message: "An active administrator session with MFA is required." };
  }

  let error: { code?: string } | null = null;
  if (mode === "account-suspend") {
    const result = await supabase.rpc("admin_suspend_customer_account", {
      p_customer_user_id: customerId,
      p_reason: reason,
      p_serious_violation: form.get("seriousViolation") === "on",
    });
    error = result.error;
  } else if (mode === "account-reactivate") {
    const result = await supabase.rpc("admin_reactivate_customer_account", {
      p_customer_user_id: customerId,
      p_reason: reason,
    });
    error = result.error;
  } else if (mode === "content-suspend" || mode === "content-reactivate") {
    const resourceType = form.get("resourceType");
    const resourceId = form.get("resourceId");
    if (typeof resourceType !== "string" ||
        !lifecycleResourceTypes.includes(resourceType as (typeof lifecycleResourceTypes)[number]) ||
        typeof resourceId !== "string" || !uuidPattern.test(resourceId)) {
      return { success: false, message: "Select a valid customer-owned item." };
    }
    const rpc = mode === "content-suspend"
      ? "admin_suspend_customer_content"
      : "admin_reactivate_customer_content";
    const result = await supabase.rpc(rpc, {
      p_resource_type: resourceType,
      p_resource_id: resourceId,
      p_reason: reason,
    });
    error = result.error;
  } else if (mode === "complimentary-grant") {
    const adId = form.get("adId");
    const positionValue = form.get("positionId");
    const startValue = form.get("startsAtUtc");
    const expiresValue = form.get("expiresAtUtc");
    if (typeof adId !== "string" || !uuidPattern.test(adId) ||
        typeof positionValue !== "string" || !/^\d+$/.test(positionValue) ||
        !Number.isSafeInteger(Number(positionValue)) ||
        typeof startValue !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(startValue) ||
        typeof expiresValue !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(expiresValue)) {
      return { success: false, message: "Select a configured position and valid UTC start and expiry times." };
    }
    const startsAt = new Date(`${startValue}:00Z`);
    const expiresAt = new Date(`${expiresValue}:00Z`);
    if (Number.isNaN(startsAt.getTime()) || Number.isNaN(expiresAt.getTime()) ||
        startsAt.toISOString().slice(0, 16) !== startValue ||
        expiresAt.toISOString().slice(0, 16) !== expiresValue || expiresAt <= startsAt) {
      return { success: false, message: "The complimentary period must end after it starts." };
    }
    const result = await supabase.rpc("admin_grant_complimentary_advertising", {
      p_ad_id: adId,
      p_position_id: Number(positionValue),
      p_starts_at: startsAt.toISOString(),
      p_expires_at: expiresAt.toISOString(),
      p_reason: reason,
    });
    error = result.error;
  } else if (mode === "payment-flag") {
    const attemptId = form.get("paymentAttemptId");
    const flagType = form.get("flagType");
    if (typeof attemptId !== "string" || !uuidPattern.test(attemptId) ||
        typeof flagType !== "string" || !["uncertain", "late", "disputed"].includes(flagType)) {
      return { success: false, message: "Select a valid payment record and reconciliation flag." };
    }
    const result = await supabase.rpc("admin_flag_customer_payment", {
      p_payment_attempt_id: attemptId,
      p_flag_type: flagType,
      p_reason: reason,
    });
    error = result.error;
  } else {
    const flagId = form.get("flagId");
    if (typeof flagId !== "string" || !uuidPattern.test(flagId)) {
      return { success: false, message: "Select an open reconciliation flag." };
    }
    const result = await supabase.rpc("admin_resolve_customer_payment_flag", {
      p_flag_id: flagId,
      p_resolution_note: reason,
    });
    error = result.error;
  }

  if (error) {
    console.error("Unable to apply customer lifecycle change:", error.code ?? "unknown");
    return { success: false, message: lifecycleErrorMessage(error.code) };
  }
  revalidatePath(`/admin/customers/${customerId}`);
  return { success: true, message: "Customer lifecycle change recorded." };
}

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
