"use server";

import { revalidatePath } from "next/cache";
import { validatePngJpegImage } from "@/lib/image-validation";
import { createServiceClient } from "@/lib/supabase/service";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";
import { isPaymentConfigured } from "@/lib/payments/configuration";

export type AdSaveState = {
  message: string;
  success: boolean;
  adId?: string;
  purchaseId?: string;
};

type SelectedOption = {
  positionId: number;
  planId: string;
  coverage: "nationwide" | "regional" | "state";
};

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function field(form: FormData, key: string, maxLength: number, required = false) {
  const value = form.get(key);
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (trimmed.length > maxLength || required && !trimmed) return null;
  return trimmed;
}

function optional(value: string) {
  return value || null;
}

function selectedOption(value: string): SelectedOption | null {
  const [positionRaw, planId, coverage, ...extra] = value.split(":");
  const positionId = Number(positionRaw);
  if (extra.length || !Number.isSafeInteger(positionId) || positionId < 1 ||
      !uuidPattern.test(planId ?? "")) {
    return null;
  }
  if (coverage === "nationwide" || coverage === "regional" || coverage === "state") {
    return { positionId, planId, coverage };
  }
  return null;
}

function databaseMessage(code: string | undefined) {
  if (code === "42501") return "This advertisement is unavailable or your customer session is not authorized.";
  if (code === "P0003") return "No current enabled placement and price match these settings, or reservation capacity is unavailable.";
  if (code === "22023" || code === "23503" || code === "23514") {
    return "Check the advertisement, placement, coverage, and category details.";
  }
  return "Unable to save the advertisement. Please review the details and try again.";
}

function revalidateAdvertisingPages() {
  revalidatePath("/customer/advertisements");
  revalidatePath("/customer");
  revalidatePath("/");
  revalidatePath("/directory");
  revalidatePath("/directory/[slug]", "page");
  revalidatePath("/events");
  revalidatePath("/events/[id]", "page");
}

export async function saveCustomerAd(
  _previous: AdSaveState,
  form: FormData,
): Promise<AdSaveState> {
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) {
    return { success: false, message: "Sign in with an active customer account to continue." };
  }
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError || !ready) {
    return { success: false, message: "An active customer session with required MFA is needed." };
  }

  const rawAdId = form.get("adId");
  const adId = typeof rawAdId === "string" && rawAdId ? rawAdId : null;
  const title = field(form, "title", 160, true);
  const content = field(form, "content", 5000);
  const landingUrl = field(form, "landingUrl", 2048, true);
  const optionRaw = field(form, "optionId", 120) ?? "";
  const option = optionRaw ? selectedOption(optionRaw) : null;
  const rawRegionId = form.get("regionId");
  const regionId = typeof rawRegionId === "string" && rawRegionId ? rawRegionId : null;
  const rawStateId = form.get("stateId");
  const stateNumber = typeof rawStateId === "string" && /^\d+$/.test(rawStateId) ? Number(rawStateId) : null;
  const stateId = stateNumber !== null && Number.isSafeInteger(stateNumber) && stateNumber <= 32767 ? stateNumber : null;
  const rawCategoryId = form.get("categoryId");
  const categoryId = typeof rawCategoryId === "string" && rawCategoryId ? rawCategoryId : null;
  const intent = form.get("intent");
  const rawGrantId = form.get("grantId");
  const grantId = typeof rawGrantId === "string" && rawGrantId ? rawGrantId : null;
  const imageEntry = form.get("adImage");

  if ((adId !== null && !uuidPattern.test(adId)) ||
      (grantId !== null && !uuidPattern.test(grantId)) ||
      !title || content === null || !landingUrl ||
      (regionId !== null && !uuidPattern.test(regionId)) ||
      (categoryId !== null && !uuidPattern.test(categoryId)) ||
      (stateNumber !== null && stateId === null) ||
      (optionRaw && !option) ||
      (!adId && !option) ||
      (intent !== "save" && intent !== "reserve" && intent !== "convert") ||
      (intent === "convert" && (!adId || !grantId || !option))) {
    return { success: false, message: "Check the advertisement details and select a configured placement to reserve it." };
  }
  let normalizedLandingUrl = "";
  try {
    const url = new URL(landingUrl);
    if ((url.protocol === "https:" || url.protocol === "http:") &&
        !url.username && !url.password && !/\s/.test(landingUrl)) {
      normalizedLandingUrl = url.href;
    }
  } catch {
    normalizedLandingUrl = "";
  }
  if (!normalizedLandingUrl) {
    return { success: false, message: "Enter a valid website address beginning with https:// or http://." };
  }
  if (imageEntry !== null && !(imageEntry instanceof File)) {
    return { success: false, message: "Choose a PNG or JPEG advertisement image." };
  }
  let image: Awaited<ReturnType<typeof validatePngJpegImage>> = null;
  if (imageEntry instanceof File && imageEntry.size > 0) {
    let adSize: "small" | "medium" | "large" | null = null;
    if (option) {
      const { data: position, error: positionError } = await supabase.from("ad_positions")
        .select("ad_size").eq("id", option.positionId).maybeSingle();
      if (positionError) {
        return { success: false, message: "Unable to verify the selected advertisement size." };
      }
      adSize = position?.ad_size ?? null;
    } else if (adId) {
      const { data: ad, error: adError } = await supabase.from("advertisements")
        .select("ad_size").eq("id", adId).maybeSingle();
      if (adError) {
        return { success: false, message: "Unable to verify the advertisement size." };
      }
      adSize = ad?.ad_size ?? null;
    }
    if (!adSize) {
      return { success: false, message: "Select a configured placement before uploading an advertisement image." };
    }
    const { data: requirement, error: requirementError } = await supabase.from("ad_size_requirements")
      .select("width_px, height_px").eq("ad_size", adSize).maybeSingle();
    if (requirementError) {
      return { success: false, message: "Unable to load the required advertisement image dimensions." };
    }
    if (!requirement) {
      return { success: false, message: "Exact image dimensions are not configured for this advertisement size." };
    }
    image = await validatePngJpegImage(imageEntry, {
      width: requirement.width_px,
      height: requirement.height_px,
    });
  }
  if (imageEntry instanceof File && imageEntry.size > 0 && !image) {
    return { success: false, message: "Upload a valid PNG or JPEG under 700 KB with the exact configured pixel dimensions." };
  }
  if ((intent === "reserve" || intent === "convert") && !option) {
    return { success: false, message: "Choose a currently configured placement before requesting a hold." };
  }
  if ((intent === "reserve" || intent === "convert") && !isPaymentConfigured()) {
    return { success: false, message: "Secure payment checkout is not configured. Save a draft and try again later." };
  }

  let reservationPlan: { billing_model: string; position_type: string } | null = null;
  let cadence: string | null = null;
  if ((intent === "reserve" || intent === "convert") && option) {
    const [plan, position] = await Promise.all([
      supabase.from("pricing_plans").select("billing_model").eq("id", option.planId).maybeSingle(),
      supabase.from("ad_positions").select("position_type").eq("id", option.positionId).maybeSingle(),
    ]);
    if (plan.error || position.error) {
      return { success: false, message: "Unable to verify the selected placement before reservation." };
    }
    if (!plan.data || !position.data) {
      return { success: false, message: "That placement is no longer available. Refresh and choose a current option." };
    }
    reservationPlan = { billing_model: plan.data.billing_model, position_type: position.data.position_type };
    cadence = field(form, "cadence", 16);
    if (reservationPlan.billing_model === "calendar_month" &&
        cadence !== "monthly" && cadence !== "annual") {
      return { success: false, message: "Choose an available monthly or annual billing option." };
    }
  }

  const { data: savedId, error: saveError } = await supabase.rpc("save_customer_ad", {
    p_ad_id: adId,
    p_title: title,
    p_content: optional(content),
    p_landing_url: normalizedLandingUrl,
    p_position_id: intent === "convert" ? null : option?.positionId ?? null,
    p_plan_id: intent === "convert" ? null : option?.planId ?? null,
    p_target_coverage: intent === "convert" ? null : option?.coverage ?? null,
    p_region_id: intent === "convert" || !option ? null : regionId,
    p_state_id: intent === "convert" || !option ? null : stateId,
    p_category_id: intent === "convert" || !option ? null : categoryId,
  });
  if (saveError || !savedId) {
    return { success: false, message: databaseMessage(saveError?.code) };
  }

  let message = "Advertisement draft saved.";
  let imageFailed = false;
  if (image) {
    const objectPath = `${user.user.id}/${savedId}/creative`;
    try {
      const service = createServiceClient();
      const upload = await service.storage.from("ad-images").upload(objectPath, image.bytes, {
        contentType: image.contentType,
        cacheControl: "0",
        upsert: true,
      });
      if (upload.error) {
        console.error("Advertisement image upload failed:", upload.error.name);
        imageFailed = true;
        message = "Advertisement draft saved, but its image could not be uploaded. No placement hold was requested.";
      } else {
        const { error: imageError } = await supabase.rpc("attach_customer_ad_image", { p_ad_id: savedId });
        if (imageError) {
          console.error("Unable to attach advertisement image:", imageError.code);
          imageFailed = true;
          message = "Advertisement draft saved, but its image could not be attached. No placement hold was requested.";
        } else {
          message = "Advertisement draft and image saved.";
        }
      }
    } catch (error) {
      console.error("Advertisement image storage is unavailable:", error instanceof Error ? error.message : "unknown error");
      imageFailed = true;
      message = "Advertisement draft saved, but image storage is unavailable. No placement hold was requested.";
    }
  }

  if ((intent === "reserve" || intent === "convert") && reservationPlan && option) {
    if (imageFailed) {
      revalidateAdvertisingPages();
      return { success: true, adId: savedId, message };
    }
    if (intent === "convert") {
      if (!grantId) {
        revalidateAdvertisingPages();
        return { success: true, adId: savedId, message: "Complimentary placement unavailable for conversion." };
      }
      const { data: purchaseId, error } = await supabase.rpc("start_complimentary_ad_conversion", {
        p_grant_id: grantId,
        p_plan_id: option.planId,
        p_cadence: reservationPlan.billing_model === "calendar_month" ? cadence! : "fixed",
      });
      if (error || !purchaseId) {
        revalidateAdvertisingPages();
        return {
          success: true,
          adId: savedId,
          message: `${message} Paid conversion was not started: ${databaseMessage(error?.code)} Check payment history if you already submitted checkout.`,
        };
      }
      revalidateAdvertisingPages();
      return {
        success: true,
        adId: savedId,
        purchaseId,
        message: "Complimentary advertising remains active until verified payment. Review the price and checkout terms to convert it.",
      };
    }
    let holdError: { code?: string } | null = null;
    let purchaseId: string | null = null;
    if (reservationPlan.billing_model === "calendar_month") {
      if (cadence !== "monthly" && cadence !== "annual") {
        revalidateAdvertisingPages();
        return { success: true, adId: savedId, message: "Draft saved. Choose a valid billing option before requesting a placement hold." };
      }
      const { data: subscriptionId, error } = await supabase.rpc("start_calendar_ad_subscription", {
        p_ad_id: savedId,
        p_plan_id: option.planId,
        p_position_type: reservationPlan.position_type,
        p_cadence: cadence,
      });
      holdError = error;
      if (!error && subscriptionId) {
        const period = await supabase.from("ad_subscription_periods").select("purchase_id")
          .eq("subscription_id", subscriptionId).eq("period_number", 1).maybeSingle();
        if (period.error) {
          revalidateAdvertisingPages();
          return {
            success: true,
            adId: savedId,
            message: "Placement held, but its payment details could not be loaded. Refresh before continuing.",
          };
        }
        purchaseId = period.data?.purchase_id ?? null;
      }
    } else if (reservationPlan.billing_model === "fixed_days") {
      const { data, error } = await supabase.rpc("reserve_ad_position", {
        p_ad_id: savedId,
        p_plan_id: option.planId,
        p_position_type: reservationPlan.position_type,
      });
      holdError = error;
      purchaseId = data;
    } else {
      revalidateAdvertisingPages();
      return { success: true, adId: savedId, message: "Draft saved. This configured billing model is not supported for customer checkout." };
    }
    if (holdError) {
      revalidateAdvertisingPages();
      return {
        success: true,
        adId: savedId,
        message: `${message} The placement was not held: ${databaseMessage(holdError.code)}`,
      };
    }
    if (!purchaseId) {
      revalidateAdvertisingPages();
      return {
        success: true,
        adId: savedId,
        message: "Draft saved and placement temporarily held, but its payment details are unavailable. Refresh before continuing.",
      };
    }
    revalidateAdvertisingPages();
    return {
      success: true,
      adId: savedId,
      purchaseId,
      message: "Placement temporarily held. Review the exact price and renewal terms before secure checkout.",
    };
  }

  revalidateAdvertisingPages();
  return { success: true, adId: savedId, message };
}

export async function setCustomerAdStatus(form: FormData) {
  const adId = form.get("adId");
  const status = form.get("status");
  if (typeof adId !== "string" || !uuidPattern.test(adId) ||
      (status !== "draft" && status !== "published")) {
    throw new Error("Invalid advertisement status request.");
  }
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) throw new Error("Sign in with an active customer account to continue.");
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) throw new Error("Unable to verify customer access.", { cause: readyError });
  if (!ready) throw new Error("An active customer session with required MFA is needed.");
  const { error } = await supabase.rpc("set_customer_ad_status", {
    p_ad_id: adId,
    p_status: status,
  });
  if (error) throw new Error(databaseMessage(error.code), { cause: error });
  revalidateAdvertisingPages();
}

async function requireCustomerAccess() {
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) throw new Error("Sign in with an active customer account to continue.");
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) throw new Error("Unable to verify customer access.", { cause: readyError });
  if (!ready) throw new Error("An active customer session with required MFA is needed.");
  return supabase;
}

export async function stopCustomerAdAutoRenewal(form: FormData) {
  const subscriptionId = form.get("subscriptionId");
  if (typeof subscriptionId !== "string" || !uuidPattern.test(subscriptionId)) {
    throw new Error("Invalid advertisement subscription.");
  }
  const supabase = await requireCustomerAccess();
  const { error } = await supabase.rpc("set_ad_auto_renewal", {
    p_subscription_id: subscriptionId,
    p_enabled: false,
  });
  if (error) throw new Error("Unable to stop automatic advertisement renewal.", { cause: error });
  revalidateAdvertisingPages();
}

export async function cancelCustomerAdSubscriptionImmediately(form: FormData) {
  const subscriptionId = form.get("subscriptionId");
  if (typeof subscriptionId !== "string" || !uuidPattern.test(subscriptionId) ||
      form.get("confirmImmediate") !== "yes") {
    throw new Error("Confirm immediate cancellation before continuing.");
  }
  const supabase = await requireCustomerAccess();
  const { error } = await supabase.rpc("cancel_calendar_ad_subscription_immediately", {
    p_subscription_id: subscriptionId,
  });
  if (error) throw new Error("Unable to cancel the advertisement subscription immediately.", { cause: error });
  revalidateAdvertisingPages();
}
