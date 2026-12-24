"use server";

import { createClient } from "@supabase/supabase-js";
import {
  emptyApplication, readApplication, validateApplication, type ApplicationState,
} from "@/lib/customer-application";
import { getSupabaseConfig } from "@/lib/supabase/config";
import type { Database } from "@/types/database.types";

type ApplicationDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      submit_customer_application: {
        Args: {
          p_full_name: string; p_business_name: string; p_description: string;
          p_email: string; p_phone: string; p_website: string; p_state_id: number;
          p_city: string; p_category_id: string;
        };
        Returns: undefined;
      };
    };
  };
};

export async function submitApplication(_previous: ApplicationState, form: FormData): Promise<ApplicationState> {
  const values = readApplication(form);
  const validationError = validateApplication(values);
  if (validationError) return { success: false, message: validationError, values };

  const { url, publishableKey } = getSupabaseConfig();
  const supabase = createClient<ApplicationDatabase>(url, publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { error } = await supabase.rpc("submit_customer_application", {
    p_full_name: values.fullName, p_business_name: values.businessName,
    p_description: values.description, p_email: values.email, p_phone: values.phone,
    p_website: values.website ? new URL(values.website).href : "", p_state_id: Number(values.stateId),
    p_city: values.city, p_category_id: values.categoryId,
  });
  if (error) {
    console.error("Customer application submission failed:", error.code);
    const message = error.code === "23505"
      ? "An application with this email is already pending. Please do not resubmit."
      : error.code === "P0001"
        ? "Application intake is temporarily at capacity. Please try again later."
        : error.code === "23503"
          ? "The selected state or category is unavailable. Please refresh the page and try again."
          : "Unable to submit your application. Please try again later.";
    return { success: false, message, values };
  }
  return {
    success: true,
    message: "Your application has been submitted and is pending review. No account has been created.",
    values: emptyApplication,
  };
}
