"use server";

import { revalidatePath } from "next/cache";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import { createClient } from "@/lib/supabase/server";
import { assertSignupDisabled, createServiceClient, getActivationUrl } from "@/lib/supabase/service";

export type ReviewState = { message: string; success: boolean };
type AdminClient = SupabaseClient<AdminDatabase>;

async function authenticatedAdmin(): Promise<AdminClient> {
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  if (claimsError || !claims?.claims.sub) throw new Error("Administrator authentication required.");
  const { data: admin, error } = await supabase.rpc("get_current_admin");
  if (error || !admin) throw new Error("Administrator MFA required.");
  return supabase;
}

function applicationId(form: FormData) {
  const value = form.get("applicationId");
  return typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
    ? value : null;
}

function databaseError(code: string | undefined) {
  if (code === "P1004") return "An account or invitation already exists for this email. Manual review is required.";
  if (code === "P0005") return "Delivery is uncertain. Automatic retry is disabled; operator investigation is required.";
  if (code === "P0003") return "The application or invitation has already been processed.";
  return "The operation could not be completed. Please refresh and try again.";
}

async function invite(supabase: AdminClient, id: string): Promise<ReviewState> {
  let service: ReturnType<typeof createServiceClient>;
  let redirectTo: string;
  try {
    service = createServiceClient();
    redirectTo = getActivationUrl();
    await assertSignupDisabled();
  } catch (error) {
    console.error("Invitation configuration check failed:", error instanceof Error ? error.message : "unknown error");
    return { success: false, message: "Invitation not sent. Verify server configuration and that public and anonymous Auth signup are disabled." };
  }

  const { data, error: startError } = await supabase.rpc("start_customer_invitation", {
    p_application_id: id,
  });
  if (startError) return { success: false, message: databaseError(startError.code) };
  if (!data || typeof data !== "object" || Array.isArray(data) ||
      typeof data.email !== "string" || typeof data.nonce !== "string") {
    console.error("Invitation start returned an invalid response.");
    return { success: false, message: "Invitation status is uncertain. Manual review is required before retrying." };
  }
  const { email, nonce } = data;
  let failureCode: string | undefined;
  try {
    const result = await service.auth.admin.inviteUserByEmail(email, {
      data: { lavairan_invite_nonce: nonce },
      redirectTo,
    });
    if (result.error) {
      failureCode = result.error.code ?? "auth_delivery_unknown";
      console.error("Invitation request failed:", failureCode);
    } else if (!result.data.user?.id) {
      failureCode = "auth_response_invalid";
      console.error("Invitation request returned no user.");
    }
  } catch (error) {
    failureCode = "auth_delivery_unknown";
    console.error("Invitation request failed:", error instanceof Error ? error.name : "unknown error");
  }

  if (failureCode) {
    const result = await service.rpc("record_customer_invitation_failure", {
      p_application_id: id, p_nonce: nonce, p_error_code: failureCode,
    });
    if (result.error) {
      console.error("Unable to record invitation failure:", result.error.code);
      return { success: false, message: "Invitation status is uncertain. Manual review is required before retrying." };
    }
  }

  const { data: application, error: statusError } = await supabase.from("customer_applications")
    .select("invitation_state").eq("id", id).single();
  revalidatePath("/admin/applications");
  if (statusError || !application) {
    console.error("Unable to verify invitation status:", statusError?.code);
    return { success: false, message: "Invitation status is uncertain. Manual review is required before retrying." };
  }
  if (application.invitation_state === "sent") return { success: true, message: "Invitation sent." };
  if (application.invitation_state === "retryable") {
    return { success: false, message: "Auth rate-limited the invitation before sending. You may retry later." };
  }
  return { success: false, message: "Delivery is uncertain. Automatic retry is disabled; operator investigation is required." };
}

export async function reviewApplication(_previous: ReviewState, form: FormData): Promise<ReviewState> {
  let supabase: AdminClient;
  try {
    supabase = await authenticatedAdmin();
  } catch {
    return { success: false, message: "An active administrator session with MFA is required." };
  }
  const id = applicationId(form);
  const decision = form.get("decision");
  const rawReason = form.get("reason");
  const reason = typeof rawReason === "string" ? rawReason.trim() : "";
  if (!id || (decision !== "approved" && decision !== "rejected") || !reason || reason.length > 500) {
    return { success: false, message: "Choose a decision and enter a reason of up to 500 characters." };
  }
  const { error } = await supabase.rpc("review_customer_application", {
    p_application_id: id, p_decision: decision, p_reason: reason,
  });
  if (error) return { success: false, message: databaseError(error.code) };
  revalidatePath("/admin/applications");
  if (decision === "rejected") return { success: true, message: "Application rejected." };
  const result = await invite(supabase, id);
  return { ...result, message: `Application approved. ${result.message}` };
}

export async function retryInvitation(_previous: ReviewState, form: FormData): Promise<ReviewState> {
  let supabase: AdminClient;
  try {
    supabase = await authenticatedAdmin();
  } catch {
    return { success: false, message: "An active administrator session with MFA is required." };
  }
  const id = applicationId(form);
  if (!id) return { success: false, message: "Invalid application." };
  return invite(supabase, id);
}
