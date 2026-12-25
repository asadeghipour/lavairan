"use server";

import { revalidatePath } from "next/cache";
import { validateBusinessLogo } from "@/lib/business-logo-validation";
import { createServiceClient } from "@/lib/supabase/service";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";

export type BusinessSaveState = {
  message: string;
  success: boolean;
  businessId?: string;
};

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const phonePattern = /^\+?[0-9\-()\s]+$/;
const emailPattern = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;

function field(form: FormData, key: string, maxLength: number) {
  const value = form.get(key);
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed && trimmed.length <= maxLength ? trimmed : trimmed ? null : "";
}

function optional(value: string | null) {
  return value ? value : null;
}

function validWebsite(value: string) {
  if (!value) return true;
  try {
    const url = new URL(value);
    return (url.protocol === "https:" || url.protocol === "http:") &&
      !url.username && !url.password && !/\s/.test(value);
  } catch {
    return false;
  }
}

function databaseMessage(code: string | undefined) {
  if (code === "42501") return "This business is unavailable or you are not authorized to change it.";
  if (code === "22023" || code === "23503") return "Check the business details, category, and location.";
  return "Unable to save the business. Please review the details and try again.";
}

export async function saveCustomerBusiness(
  _previous: BusinessSaveState,
  form: FormData,
): Promise<BusinessSaveState> {
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) return { success: false, message: "Sign in with an active customer account to continue." };
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError || !ready) return { success: false, message: "An active customer session with required MFA is needed." };

  const rawId = form.get("businessId");
  const businessId = typeof rawId === "string" && rawId ? rawId : null;
  const name = field(form, "name", 160);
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
  const categoryIds = rawCategoryIds.filter((categoryId): categoryId is string => typeof categoryId === "string");
  const listingStatus = form.get("listingStatus");
  const logoEntry = form.get("logo");

  if ((businessId !== null && !uuidPattern.test(businessId)) ||
      !name || description === null || website === null || phone === null || email === null ||
      streetAddress === null || zipCode === null || !Number.isInteger(stateId) ||
      categoryIds.length !== rawCategoryIds.length || categoryIds.length < 1 || categoryIds.length > 20 ||
      categoryIds.some((categoryId) => !uuidPattern.test(categoryId)) ||
      (cityId !== null && !uuidPattern.test(cityId)) ||
      (listingStatus !== "draft" && listingStatus !== "published") ||
      (phone && !phonePattern.test(phone)) || (email && !emailPattern.test(email)) ||
      !validWebsite(website)) {
    return { success: false, message: "Check required fields and use valid contact, website, category, and location values." };
  }
  if (logoEntry !== null && !(logoEntry instanceof File)) {
    return { success: false, message: "Choose a PNG or JPEG logo file." };
  }
  const logo = logoEntry instanceof File && logoEntry.size > 0
    ? await validateBusinessLogo(logoEntry)
    : null;
  if (logoEntry instanceof File && logoEntry.size > 0 && !logo) {
    return { success: false, message: "Logo must be a valid PNG or JPEG, no larger than 700 KB, with image dimensions up to 4096 pixels." };
  }

  const { data: savedId, error: saveError } = await supabase.rpc("save_customer_business", {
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
    p_publish: listingStatus === "published",
  });
  if (saveError || !savedId) return { success: false, message: databaseMessage(saveError?.code) };

  let message = "Business saved.";
  if (logo) {
    const objectPath = `${user.user.id}/${savedId}/logo`;
    try {
      const service = createServiceClient();
      const upload = await service.storage.from("business-logos").upload(objectPath, logo.bytes, {
        contentType: logo.contentType,
        cacheControl: "0",
        upsert: true,
      });
      if (upload.error) {
        console.error("Business logo upload failed:", upload.error.name);
        message = "Business details saved, but the logo could not be uploaded. Please retry the logo upload.";
      } else {
        const { data: publicUrl } = service.storage.from("business-logos").getPublicUrl(objectPath);
        const { error: logoError } = await supabase.from("businesses").update({ logo_url: publicUrl.publicUrl })
          .eq("id", savedId).eq("owner_id", user.user.id);
        if (logoError) {
          console.error("Unable to save the business logo reference:", logoError.code);
          message = "Business details saved, but the logo could not be attached. Please retry the logo upload.";
        } else {
          message = "Business and logo saved.";
        }
      }
    } catch (error) {
      console.error("Business logo storage is unavailable:", error instanceof Error ? error.message : "unknown error");
      message = "Business details saved, but logo storage is unavailable. Please contact support.";
    }
  }

  revalidatePath("/customer/businesses");
  revalidatePath("/customer");
  revalidatePath("/directory");
  revalidatePath("/directory/[slug]", "page");
  return { success: true, businessId: savedId, message };
}
