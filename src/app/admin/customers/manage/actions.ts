"use server";

import { revalidatePath } from "next/cache";
import { validatePngJpegImage } from "@/lib/image-validation";
import { createServiceClient } from "@/lib/supabase/service";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import type { BusinessSaveState } from "@/app/customer/businesses/actions";
import type { EventSaveState } from "@/app/customer/events/actions";
import type { AdSaveState } from "@/app/customer/advertisements/actions";
import {
  CUSTOMER_SUPPORT_COOKIE,
  readCustomerSupportSession,
} from "@/lib/admin-customer-support";
import { cookies } from "next/headers";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const phonePattern = /^\+?[0-9\-()\s]+$/;
const emailPattern = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;
const datePattern = /^\d{4}-\d{2}-\d{2}$/;
const timePattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;

function field(form: FormData, key: string, maxLength: number) {
  const value = form.get(key);
  if (typeof value !== "string") return null;
  const text = value.trim();
  return text && text.length <= maxLength ? text : text ? null : "";
}

function requiredField(form: FormData, key: string, maxLength: number) {
  const value = field(form, key, maxLength);
  return value ? value : null;
}

function optional(value: string | null) {
  return value || null;
}

async function supportActionContext() {
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) return null;
  const sessionId = (await cookies()).get(CUSTOMER_SUPPORT_COOKIE)?.value;
  if (!sessionId) return null;
  const session = await readCustomerSupportSession(supabase, sessionId);
  if (!session?.can_manage) return null;
  return { supabase, session, sessionId };
}

function supportRequired() {
  return {
    success: false,
    message: "An active administrator support session and eligible customer account are required.",
  };
}

async function uploadCustomerImage(
  bucket: "business-logos" | "event-images" | "ad-images",
  path: string,
  bytes: Uint8Array,
  contentType: string,
) {
  const service = createServiceClient();
  return service.storage.from(bucket).upload(path, bytes, {
    contentType,
    cacheControl: "0",
    upsert: true,
  });
}

export async function saveSupportBusiness(
  _previous: BusinessSaveState,
  form: FormData,
): Promise<BusinessSaveState> {
  const context = await supportActionContext();
  if (!context) return supportRequired();
  const rawId = form.get("businessId");
  const businessId = typeof rawId === "string" && rawId ? rawId : null;
  const name = requiredField(form, "name", 160);
  const description = field(form, "description", 2000);
  const website = field(form, "website", 2048);
  const phone = field(form, "phone", 30);
  const email = field(form, "email", 254);
  const streetAddress = field(form, "streetAddress", 200);
  const zipCode = field(form, "zipCode", 20);
  const rawStateId = form.get("stateId");
  const stateId = typeof rawStateId === "string" && /^\d+$/.test(rawStateId) ? Number(rawStateId) : NaN;
  const rawCityId = form.get("cityId");
  const cityId = typeof rawCityId === "string" && rawCityId ? rawCityId : null;
  const rawCategoryIds = form.getAll("categoryIds");
  const categoryIds = rawCategoryIds.filter((id): id is string => typeof id === "string");
  const status = form.get("listingStatus");
  const logoEntry = form.get("logo");

  if ((businessId !== null && !uuidPattern.test(businessId)) ||
      !name || description === null || website === null || phone === null || email === null ||
      streetAddress === null || zipCode === null || !Number.isInteger(stateId) ||
      categoryIds.length !== rawCategoryIds.length || categoryIds.length < 1 || categoryIds.length > 20 ||
      categoryIds.some((id) => !uuidPattern.test(id)) ||
      (cityId !== null && !uuidPattern.test(cityId)) ||
      (status !== "draft" && status !== "published") ||
      (phone && !phonePattern.test(phone)) || (email && !emailPattern.test(email))) {
    return { success: false, message: "Check required business, contact, category, and location values." };
  }
  if (website) {
    try {
      const url = new URL(website);
      if ((url.protocol !== "https:" && url.protocol !== "http:") || url.username || url.password ||
          /\s/.test(website)) throw new Error("invalid_url");
    } catch {
      return { success: false, message: "Enter a valid HTTP or HTTPS business website." };
    }
  }
  if (logoEntry !== null && !(logoEntry instanceof File)) {
    return { success: false, message: "Choose a PNG or JPEG logo file." };
  }
  const logo = logoEntry instanceof File && logoEntry.size > 0
    ? await validatePngJpegImage(logoEntry)
    : null;
  if (logoEntry instanceof File && logoEntry.size > 0 && !logo) {
    return { success: false, message: "Logo must be a valid PNG or JPEG no larger than 700 KB." };
  }

  const { data: savedId, error } = await context.supabase.rpc("admin_save_customer_business", {
    p_support_session_id: context.sessionId,
    p_business_id: businessId,
    p_name: name,
    p_description: optional(description),
    p_website_url: optional(website),
    p_phone: optional(phone),
    p_email: optional(email),
    p_street_address: optional(streetAddress),
    p_city_id: cityId,
    p_state_id: stateId,
    p_zip_code: optional(zipCode),
    p_category_ids: categoryIds,
    p_publish: status === "published",
  });
  if (error || !savedId) {
    console.error("Administrator support business save failed:", error?.code ?? "empty_id");
    return { success: false, message: "Business could not be saved. Check the account, listing status, and values." };
  }

  let message = "Business saved. The change is recorded in the administrator audit log.";
  if (logo) {
    const path = `${context.session.customer_user_id}/${savedId}/logo`;
    try {
      const upload = await uploadCustomerImage("business-logos", path, logo.bytes, logo.contentType);
      if (upload.error) {
        console.error("Administrator support business logo upload failed:", upload.error.name);
        message = "Business saved, but its logo upload failed. Retry the image separately.";
      } else {
        const { error: attachError } = await context.supabase.rpc("admin_attach_customer_business_logo", {
          p_support_session_id: context.sessionId,
          p_business_id: savedId,
          p_storage_path: path,
        });
        if (attachError) {
          console.error("Administrator support business logo attach failed:", attachError.code);
          message = "Business saved, but its logo could not be attached. Retry the image separately.";
        } else {
          message = "Business and logo saved. The change is recorded in the administrator audit log.";
        }
      }
    } catch (uploadError) {
      console.error("Administrator support business logo storage failed:",
        uploadError instanceof Error ? uploadError.name : "unknown");
      message = "Business saved, but logo storage is unavailable. Retry the image separately.";
    }
  }
  revalidatePath("/admin/customers/manage");
  revalidatePath("/admin/customers/manage/businesses");
  revalidatePath("/directory");
  revalidatePath("/directory/[slug]", "page");
  return { success: true, businessId: savedId, message };
}

function validDate(value: string) {
  if (!datePattern.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00.000Z`);
  return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
}

function validTimeZone(value: string) {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: value });
    return true;
  } catch {
    return false;
  }
}

function validTicketUrl(value: string) {
  if (!value) return true;
  try {
    const url = new URL(value);
    return (url.protocol === "https:" || url.protocol === "http:") &&
      !url.username && !url.password && !/\s/.test(value);
  } catch {
    return false;
  }
}

export async function saveSupportEvent(
  _previous: EventSaveState,
  form: FormData,
): Promise<EventSaveState> {
  const context = await supportActionContext();
  if (!context) return supportRequired();
  const rawId = form.get("eventId");
  const eventId = typeof rawId === "string" && rawId ? rawId : null;
  const title = requiredField(form, "title", 160);
  const description = field(form, "description", 5000);
  const venueName = field(form, "venueName", 160);
  const streetAddress = field(form, "streetAddress", 240);
  const zipCode = field(form, "zipCode", 20);
  const stateRaw = form.get("stateId");
  const stateId = typeof stateRaw === "string" && /^\d+$/.test(stateRaw) ? Number(stateRaw) : NaN;
  const cityRaw = form.get("cityId");
  const cityId = typeof cityRaw === "string" ? cityRaw : "";
  const startDate = requiredField(form, "startDate", 10);
  const startTime = requiredField(form, "startTime", 5);
  const endDate = requiredField(form, "endDate", 10);
  const endTime = requiredField(form, "endTime", 5);
  const timeZone = requiredField(form, "eventTimezone", 100);
  const ticketUrl = field(form, "ticketUrl", 2048);
  const status = form.get("status");
  const imageEntry = form.get("eventImage");

  if ((eventId !== null && !uuidPattern.test(eventId)) ||
      !title || description === null || venueName === null || streetAddress === null || zipCode === null ||
      !Number.isInteger(stateId) || !uuidPattern.test(cityId) ||
      !startDate || !validDate(startDate) || !startTime || !timePattern.test(startTime) ||
      !endDate || !validDate(endDate) || !endTime || !timePattern.test(endTime) ||
      !timeZone || !validTimeZone(timeZone) || ticketUrl === null || !validTicketUrl(ticketUrl) ||
      endDate < startDate || endDate === startDate && endTime <= startTime ||
      (status !== "draft" && status !== "published")) {
    return { success: false, message: "Check event details, date/time range, time zone, ticket link, and location." };
  }
  if (imageEntry !== null && !(imageEntry instanceof File)) {
    return { success: false, message: "Choose a PNG or JPEG event image." };
  }
  const image = imageEntry instanceof File && imageEntry.size > 0
    ? await validatePngJpegImage(imageEntry)
    : null;
  if (imageEntry instanceof File && imageEntry.size > 0 && !image) {
    return { success: false, message: "Event image must be a valid PNG or JPEG no larger than 700 KB." };
  }

  const { data: savedId, error } = await context.supabase.rpc("admin_save_customer_event", {
    p_support_session_id: context.sessionId,
    p_event_id: eventId,
    p_title: title,
    p_description: optional(description),
    p_venue_name: optional(venueName),
    p_street_address: optional(streetAddress),
    p_zip_code: optional(zipCode),
    p_state_id: stateId,
    p_city_id: cityId,
    p_start_date: startDate,
    p_start_time: `${startTime}:00`,
    p_end_date: endDate,
    p_end_time: `${endTime}:00`,
    p_event_timezone: timeZone,
    p_ticket_url: optional(ticketUrl),
    p_sold_out: form.get("soldOut") === "on",
    p_publish: status === "published",
  });
  if (error || !savedId) {
    console.error("Administrator support event save failed:", error?.code ?? "empty_id");
    return { success: false, message: "Event could not be saved. Check the account, moderation status, and values." };
  }
  let message = "Event saved. The change is recorded in the administrator audit log.";
  if (image) {
    const path = `${context.session.customer_user_id}/${savedId}/image`;
    try {
      const upload = await uploadCustomerImage("event-images", path, image.bytes, image.contentType);
      if (upload.error) {
        console.error("Administrator support event image upload failed:", upload.error.name);
        message = "Event saved, but its image upload failed. Retry the image separately.";
      } else {
        const { error: attachError } = await context.supabase.rpc("admin_attach_customer_event_image", {
          p_support_session_id: context.sessionId,
          p_event_id: savedId,
          p_storage_path: path,
        });
        if (attachError) {
          console.error("Administrator support event image attach failed:", attachError.code);
          message = "Event saved, but its image could not be attached. Retry the image separately.";
        } else {
          message = "Event and image saved. The change is recorded in the administrator audit log.";
        }
      }
    } catch (uploadError) {
      console.error("Administrator support event image storage failed:",
        uploadError instanceof Error ? uploadError.name : "unknown");
      message = "Event saved, but image storage is unavailable. Retry the image separately.";
    }
  }
  revalidatePath("/admin/customers/manage");
  revalidatePath("/admin/customers/manage/events");
  revalidatePath("/events");
  revalidatePath(`/events/${savedId}`);
  revalidatePath("/");
  return { success: true, eventId: savedId, message };
}

type SelectedOption = { positionId: number; planId: string; coverage: "nationwide" | "regional" | "state" };

function selectedOption(value: string): SelectedOption | null {
  const [positionRaw, planId, coverage, ...extra] = value.split(":");
  const positionId = Number(positionRaw);
  if (extra.length || !Number.isSafeInteger(positionId) || positionId < 1 ||
      !uuidPattern.test(planId ?? "") ||
      (coverage !== "nationwide" && coverage !== "regional" && coverage !== "state")) return null;
  return { positionId, planId, coverage };
}

export async function saveSupportAdDraft(
  _previous: AdSaveState,
  form: FormData,
): Promise<AdSaveState> {
  const context = await supportActionContext();
  if (!context) return supportRequired();
  const rawAdId = form.get("adId");
  const adId = typeof rawAdId === "string" && rawAdId ? rawAdId : null;
  const title = requiredField(form, "title", 160);
  const content = field(form, "content", 5000);
  const landingUrl = requiredField(form, "landingUrl", 2048);
  const optionRaw = field(form, "optionId", 120) ?? "";
  const option = optionRaw ? selectedOption(optionRaw) : null;
  const regionRaw = form.get("regionId");
  const regionId = typeof regionRaw === "string" && regionRaw ? regionRaw : null;
  const stateRaw = form.get("stateId");
  const parsedState = typeof stateRaw === "string" && /^\d+$/.test(stateRaw) ? Number(stateRaw) : null;
  const stateId = parsedState !== null && Number.isSafeInteger(parsedState) && parsedState <= 32767
    ? parsedState : null;
  const categoryRaw = form.get("categoryId");
  const categoryId = typeof categoryRaw === "string" && categoryRaw ? categoryRaw : null;
  const imageEntry = form.get("adImage");

  if ((form.get("intent") !== "save") ||
      (adId !== null && !uuidPattern.test(adId)) || !title || content === null || !landingUrl ||
      (regionId !== null && !uuidPattern.test(regionId)) ||
      (categoryId !== null && !uuidPattern.test(categoryId)) ||
      (parsedState !== null && stateId === null) || (optionRaw && !option) ||
      (!adId && !option)) {
    return { success: false, message: "Check the draft details and choose a configured placement for a new advertisement." };
  }
  let normalizedLandingUrl = "";
  try {
    const url = new URL(landingUrl);
    if ((url.protocol === "https:" || url.protocol === "http:") &&
        !url.username && !url.password && !/\s/.test(landingUrl)) normalizedLandingUrl = url.href;
  } catch {
    normalizedLandingUrl = "";
  }
  if (!normalizedLandingUrl) return { success: false, message: "Enter a valid HTTP or HTTPS customer website." };
  if (imageEntry !== null && !(imageEntry instanceof File)) {
    return { success: false, message: "Choose a PNG or JPEG advertisement image." };
  }

  let adSize: "small" | "medium" | "large" | null = null;
  if (option) {
    const { data: position, error } = await context.supabase.from("ad_positions")
      .select("ad_size").eq("id", option.positionId).maybeSingle();
    if (error) return { success: false, message: "Unable to verify the configured draft placement." };
    adSize = position?.ad_size ?? null;
  } else if (adId) {
    const { data: existingAd, error } = await context.supabase.from("advertisements")
      .select("ad_size").eq("id", adId).eq("owner_id", context.session.customer_user_id).maybeSingle();
    if (error) return { success: false, message: "Unable to verify the existing customer draft." };
    adSize = existingAd?.ad_size ?? null;
  }
  let image: Awaited<ReturnType<typeof validatePngJpegImage>> = null;
  if (imageEntry instanceof File && imageEntry.size > 0) {
    if (!adSize) return { success: false, message: "Choose a configured image size before uploading a creative." };
    const { data: requirement, error } = await context.supabase.from("ad_size_requirements")
      .select("width_px, height_px").eq("ad_size", adSize).maybeSingle();
    if (error || !requirement) {
      return { success: false, message: "Exact image dimensions are not configured for this advertisement size." };
    }
    image = await validatePngJpegImage(imageEntry, {
      width: requirement.width_px,
      height: requirement.height_px,
    });
    if (!image) return { success: false, message: "Use a valid PNG or JPEG under 700 KB with the exact configured dimensions." };
  }

  const { data: savedId, error } = await context.supabase.rpc("admin_save_customer_ad_draft", {
    p_support_session_id: context.sessionId,
    p_ad_id: adId,
    p_title: title,
    p_content: optional(content),
    p_landing_url: normalizedLandingUrl,
    p_position_id: option?.positionId ?? null,
    p_plan_id: option?.planId ?? null,
    p_target_coverage: option?.coverage ?? null,
    p_region_id: option ? regionId : null,
    p_state_id: option ? stateId : null,
    p_category_id: option ? categoryId : null,
  });
  if (error || !savedId) {
    console.error("Administrator support advertisement draft save failed:", error?.code ?? "empty_id");
    return { success: false, message: "Draft could not be saved. Paid, reserved, suspended, or unavailable ads cannot be changed in support mode." };
  }

  let message = "Advertisement draft saved. No payment, reservation, or customer consent was created.";
  if (image) {
    const path = `${context.session.customer_user_id}/${savedId}/creative`;
    try {
      const upload = await uploadCustomerImage("ad-images", path, image.bytes, image.contentType);
      if (upload.error) {
        console.error("Administrator support ad image upload failed:", upload.error.name);
        message = "Draft saved, but its image upload failed. Retry the image separately.";
      } else {
        const { error: attachError } = await context.supabase.rpc("admin_attach_customer_ad_draft_image", {
          p_support_session_id: context.sessionId,
          p_ad_id: savedId,
        });
        if (attachError) {
          console.error("Administrator support ad image attach failed:", attachError.code);
          message = "Draft saved, but its image could not be attached. Retry the image separately.";
        } else {
          message = "Advertisement draft and image saved. No payment, reservation, or customer consent was created.";
        }
      }
    } catch (uploadError) {
      console.error("Administrator support ad image storage failed:",
        uploadError instanceof Error ? uploadError.name : "unknown");
      message = "Draft saved, but image storage is unavailable. Retry the image separately.";
    }
  }
  revalidatePath("/admin/customers/manage");
  revalidatePath("/admin/customers/manage/advertisements");
  revalidatePath("/");
  revalidatePath("/directory");
  revalidatePath("/events");
  return { success: true, adId: savedId, message };
}
