"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import type { ActivationDatabase } from "@/lib/supabase/activation-database";

export type PublishState = { message: string; success: boolean };

export async function publishAgreement(_previous: PublishState, form: FormData): Promise<PublishState> {
  const supabase = await createClient<ActivationDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) {
    return { success: false, message: "An active administrator session with MFA is required." };
  }
  const kind = form.get("kind");
  const version = form.get("version");
  const body = form.get("body");
  if (typeof kind !== "string" || !["customer_agreement", "terms_of_service", "privacy_policy"].includes(kind) ||
      typeof version !== "string" || !version.trim() || version.trim().length > 100 ||
      typeof body !== "string" || !body.trim() || body.length > 100000) {
    return { success: false, message: "Enter a document type, version, and approved document text." };
  }
  const { error } = await supabase.rpc("publish_agreement", {
    p_kind: kind, p_version: version, p_body: body,
  });
  if (error) {
    console.error("Agreement publication failed:", error.code);
    return { success: false, message: error.code === "23505" ? "That version already exists for this document." : "Unable to publish the document." };
  }
  revalidatePath("/admin/agreements");
  return { success: true, message: "Document published." };
}
