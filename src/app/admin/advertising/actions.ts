"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";

export type AdminAdvertisingActionState = { success: boolean; message: string };

const failed = (message: string): AdminAdvertisingActionState => ({ success: false, message });

async function getAdminClient() {
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) {
    if (claimsError || adminError) {
      console.error("Administrator advertising authorization failed:", claimsError?.code ?? adminError?.code);
    }
    return null;
  }
  return supabase;
}

function textField(form: FormData, name: string, maxLength: number) {
  const value = form.get(name);
  if (typeof value !== "string") return null;
  const text = value.trim();
  return text && text.length <= maxLength ? text : null;
}

function errorState(code: string | undefined, operation: string): AdminAdvertisingActionState {
  console.error(`Administrator advertising ${operation} failed:`, code ?? "unknown");
  if (code === "42501" || code === "P0001") {
    return failed("An active administrator session with MFA is required.");
  }
  return failed("Unable to save this configuration. Check the values and active reservations, then try again.");
}

function refreshAdvertising() {
  revalidatePath("/admin/advertising");
  revalidatePath("/customer/advertisements");
}

export async function configureAdSizeRequirement(
  _previous: AdminAdvertisingActionState,
  form: FormData,
): Promise<AdminAdvertisingActionState> {
  const supabase = await getAdminClient();
  if (!supabase) return failed("An active administrator session with MFA is required.");
  const size = form.get("adSize");
  const width = Number(form.get("widthPx"));
  const height = Number(form.get("heightPx"));
  const reason = textField(form, "reason", 500);
  if ((size !== "small" && size !== "medium" && size !== "large") ||
      !Number.isSafeInteger(width) || !Number.isSafeInteger(height) ||
      !reason) {
    return failed("Enter a supported image size, pixel dimensions, and an audit reason.");
  }
  const { error } = await supabase.rpc("admin_set_ad_size_requirement", {
    p_ad_size: size,
    p_width_px: width,
    p_height_px: height,
    p_reason: reason,
  });
  if (error) return errorState(error.code, "image dimensions");
  refreshAdvertising();
  return { success: true, message: "Required image dimensions saved." };
}

export async function configureAdPosition(
  _previous: AdminAdvertisingActionState,
  form: FormData,
): Promise<AdminAdvertisingActionState> {
  const supabase = await getAdminClient();
  if (!supabase) return failed("An active administrator session with MFA is required.");
  const positionId = Number(form.get("positionId"));
  const rawSize = form.get("adSize");
  const adSize = rawSize === "small" || rawSize === "medium" || rawSize === "large" ? rawSize : null;
  const enabled = form.get("enabled") === "on";
  const reason = textField(form, "reason", 500);
  if (!Number.isSafeInteger(positionId) || positionId < 1 || !reason) {
    return failed("Choose a valid position setting and enter an audit reason.");
  }
  const { error } = await supabase.rpc("admin_configure_ad_position", {
    p_position_id: positionId,
    p_enabled: enabled,
    p_ad_size: adSize,
    p_reason: reason,
  });
  if (error) return errorState(error.code, "position settings");
  refreshAdvertising();
  return { success: true, message: "Position settings saved." };
}

export async function configureAdvertisingMonthlyPrice(
  _previous: AdminAdvertisingActionState,
  form: FormData,
): Promise<AdminAdvertisingActionState> {
  const supabase = await getAdminClient();
  if (!supabase) return failed("An active administrator session with MFA is required.");
  const rawConfiguration = form.get("configuration");
  const [page, positionType, adSize, coverage, strategy, ...extra] =
    typeof rawConfiguration === "string" ? rawConfiguration.split(":") : [];
  const rawPrice = form.get("price");
  const reason = textField(form, "reason", 500);
  if (extra.length !== 0 ||
      (page !== "homepage" && page !== "directory" && page !== "category" && page !== "events") ||
      (positionType !== "top_banner" && positionType !== "left_sidebar" && positionType !== "right_sidebar") ||
      (adSize !== "small" && adSize !== "medium" && adSize !== "large") ||
      (coverage !== "nationwide" && coverage !== "regional" && coverage !== "state") ||
      (strategy !== "fixed" && strategy !== "rotating") ||
      typeof rawPrice !== "string" || !/^\d{1,8}(?:\.\d{1,2})?$/.test(rawPrice) ||
      !reason) {
    return failed("Enter a valid placement, coverage, positive monthly amount, and audit reason.");
  }
  const priceCents = Math.round(Number(rawPrice) * 100);
  if (!Number.isSafeInteger(priceCents) || priceCents < 1 || priceCents > 2_147_483_647) {
    return failed("The monthly amount is outside the supported range.");
  }
  const { error } = await supabase.rpc("admin_set_advertising_monthly_price", {
    p_page: page,
    p_position_type: positionType,
    p_ad_size: adSize,
    p_coverage: coverage,
    p_strategy: strategy,
    p_price_cents: priceCents,
    p_reason: reason,
  });
  if (error) return errorState(error.code, "monthly pricing");
  refreshAdvertising();
  return { success: true, message: "Monthly price version saved." };
}

export async function configureAdvertisingAnnualDiscount(
  _previous: AdminAdvertisingActionState,
  form: FormData,
): Promise<AdminAdvertisingActionState> {
  const supabase = await getAdminClient();
  if (!supabase) return failed("An active administrator session with MFA is required.");
  const rawDiscount = form.get("discountPercent");
  const reason = textField(form, "reason", 500);
  if (typeof rawDiscount !== "string" || !/^\d{1,2}(?:\.\d{1,2})?$/.test(rawDiscount) ||
      !reason) {
    return failed("Enter an annual discount from 0% to 99.99% and an audit reason.");
  }
  const discountBasisPoints = Math.round(Number(rawDiscount) * 100);
  if (!Number.isSafeInteger(discountBasisPoints) || discountBasisPoints < 0 ||
      discountBasisPoints > 9999) {
    return failed("The annual discount must be between 0% and 99.99%.");
  }
  const { error } = await supabase.rpc("admin_set_advertising_annual_discount", {
    p_discount_basis_points: discountBasisPoints,
    p_reason: reason,
  });
  if (error) return errorState(error.code, "annual discount");
  refreshAdvertising();
  return { success: true, message: "Annual discount saved." };
}
