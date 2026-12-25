"use server";

import { revalidatePath } from "next/cache";
import { validatePngJpegImage } from "@/lib/image-validation";
import { createServiceClient } from "@/lib/supabase/service";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";

export type EventSaveState = {
  message: string;
  success: boolean;
  eventId?: string;
};

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const datePattern = /^\d{4}-\d{2}-\d{2}$/;
const timePattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;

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

function validDate(value: string) {
  if (!datePattern.test(value)) return false;
  const date = new Date(`${value}T00:00:00.000Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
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

function databaseMessage(code: string | undefined) {
  if (code === "42501") return "This event is unavailable or you are not authorized to change it.";
  if (code === "22023" || code === "23503" || code === "23514") {
    return "Check the event dates, time zone, ticket link, and location.";
  }
  return "Unable to save the event. Please review the details and try again.";
}

export async function saveCustomerEvent(
  _previous: EventSaveState,
  form: FormData,
): Promise<EventSaveState> {
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) return { success: false, message: "Sign in with an active customer account to continue." };
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError || !ready) return { success: false, message: "An active customer session with required MFA is needed." };

  const rawId = form.get("eventId");
  const eventId = typeof rawId === "string" && rawId ? rawId : null;
  const title = field(form, "title", 160, true);
  const description = field(form, "description", 5000);
  const venueName = field(form, "venueName", 160);
  const streetAddress = field(form, "streetAddress", 240);
  const zipCode = field(form, "zipCode", 20);
  const stateRaw = form.get("stateId");
  const stateId = typeof stateRaw === "string" && /^\d+$/.test(stateRaw) ? Number(stateRaw) : NaN;
  const cityRaw = form.get("cityId");
  const cityId = typeof cityRaw === "string" ? cityRaw : "";
  const startDate = field(form, "startDate", 10, true);
  const startTime = field(form, "startTime", 5, true);
  const endDate = field(form, "endDate", 10, true);
  const endTime = field(form, "endTime", 5, true);
  const timeZone = field(form, "eventTimezone", 100, true);
  const ticketUrl = field(form, "ticketUrl", 2048);
  const status = form.get("status");
  const imageEntry = form.get("eventImage");

  if ((eventId !== null && !uuidPattern.test(eventId)) ||
      !title || description === null || venueName === null || streetAddress === null || zipCode === null ||
      !Number.isInteger(stateId) || !uuidPattern.test(cityId) ||
      !startDate || !validDate(startDate) || !startTime || !timePattern.test(startTime) ||
      !endDate || !validDate(endDate) || !endTime || !timePattern.test(endTime) ||
      !timeZone || !validTimeZone(timeZone) || ticketUrl === null || !validTicketUrl(ticketUrl) ||
      (endDate < startDate || endDate === startDate && endTime <= startTime) ||
      (status !== "draft" && status !== "published")) {
    return { success: false, message: "Check required event details, a valid date/time range, time zone, and location." };
  }
  if (imageEntry !== null && !(imageEntry instanceof File)) {
    return { success: false, message: "Choose a PNG or JPEG event image." };
  }
  const image = imageEntry instanceof File && imageEntry.size > 0
    ? await validatePngJpegImage(imageEntry)
    : null;
  if (imageEntry instanceof File && imageEntry.size > 0 && !image) {
    return { success: false, message: "Event images must be valid PNG or JPEG files under 700 KB and within supported dimensions." };
  }

  const { data: savedId, error: saveError } = await supabase.rpc("save_customer_event", {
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
  if (saveError || !savedId) return { success: false, message: databaseMessage(saveError?.code) };

  let message = "Event saved.";
  if (image) {
    const objectPath = `${user.user.id}/${savedId}/image`;
    try {
      const service = createServiceClient();
      const upload = await service.storage.from("event-images").upload(objectPath, image.bytes, {
        contentType: image.contentType,
        cacheControl: "0",
        upsert: true,
      });
      if (upload.error) {
        console.error("Event image upload failed:", upload.error.name);
        message = "Event details saved, but the image could not be uploaded. Please retry the image upload.";
      } else {
        const { data: publicUrl } = service.storage.from("event-images").getPublicUrl(objectPath);
        const { data: updated, error: imageError } = await supabase.from("events")
          .update({ image_url: publicUrl.publicUrl })
          .eq("id", savedId).eq("owner_id", user.user.id).select("id").maybeSingle();
        if (imageError || !updated) {
          console.error("Unable to save the event image reference:", imageError?.code ?? "not_found");
          message = "Event details saved, but the image could not be attached. Please retry the image upload.";
        } else {
          message = "Event and image saved.";
        }
      }
    } catch (error) {
      console.error("Event image storage is unavailable:", error instanceof Error ? error.message : "unknown error");
      message = "Event details saved, but image storage is unavailable. Please contact support.";
    }
  }

  revalidatePath("/customer/events");
  revalidatePath("/customer");
  revalidatePath("/events");
  revalidatePath(`/events/${savedId}`);
  revalidatePath("/");
  return { success: true, eventId: savedId, message };
}
