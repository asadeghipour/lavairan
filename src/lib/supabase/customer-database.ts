import type { Database } from "@/types/database.types";

export type CustomerDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables" | "Functions"> & {
    Tables: Omit<Database["public"]["Tables"], "ad_size_requirements"> & {
      ad_size_requirements: {
        Row: {
          ad_size: Database["public"]["Enums"]["ad_size"];
          width_px: number;
          height_px: number;
          updated_at: string;
          updated_by: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Functions: Omit<Database["public"]["Functions"],
      "customer_session_ready" | "save_customer_business" | "save_customer_event" |
      "save_customer_ad" | "set_customer_ad_status" | "attach_customer_ad_image" |
      "get_customer_ad_annual_price" | "get_customer_payment_history" |
      "start_complimentary_ad_conversion"> & {
      customer_session_ready: { Args: Record<PropertyKey, never>; Returns: boolean };
      save_customer_business: {
        Args: {
          p_business_id: string | null;
          p_name: string;
          p_description: string | null;
          p_website_url: string | null;
          p_phone: string | null;
          p_email: string | null;
          p_street_address: string | null;
          p_city_id: string | null;
          p_state_id: number;
          p_zip_code: string | null;
          p_category_ids: string[];
          p_publish: boolean;
        };
        Returns: string;
      };
      save_customer_event: {
        Args: {
          p_event_id: string | null;
          p_title: string;
          p_description: string | null;
          p_venue_name: string | null;
          p_street_address: string | null;
          p_zip_code: string | null;
          p_state_id: number;
          p_city_id: string;
          p_start_date: string;
          p_start_time: string;
          p_end_date: string;
          p_end_time: string;
          p_event_timezone: string;
          p_ticket_url: string | null;
          p_sold_out: boolean;
          p_publish: boolean;
        };
        Returns: string;
      };
      save_customer_ad: {
        Args: {
          p_ad_id: string | null;
          p_title: string;
          p_content: string | null;
          p_landing_url: string;
          p_position_id: number | null;
          p_plan_id: string | null;
          p_target_coverage: string | null;
          p_region_id: string | null;
          p_state_id: number | null;
          p_category_id: string | null;
        };
        Returns: string;
      };
      set_customer_ad_status: {
        Args: {
          p_ad_id: string;
          p_status: Database["public"]["Enums"]["content_status"];
        };
        Returns: string;
      };
      attach_customer_ad_image: {
        Args: { p_ad_id: string };
        Returns: string;
      };
      get_customer_ad_annual_price: {
        Args: { p_plan_id: string };
        Returns: number | null;
      };
      get_customer_payment_history: {
        Args: Record<PropertyKey, never>;
        Returns: {
          attempt_id: string;
          purchase_id: string;
          advertisement_title: string;
          status: string;
          amount_cents: number;
          currency: string;
          billing_period: string | null;
          starts_at: string;
          expires_at: string | null;
          transaction_id: string | null;
          card_brand: string | null;
          card_last_four: string | null;
          failure_code: string | null;
          created_at: string;
          completed_at: string | null;
        }[];
      };
      start_complimentary_ad_conversion: {
        Args: {
          p_grant_id: string;
          p_plan_id: string;
          p_cadence: string;
        };
        Returns: string;
      };
    };
  };
};
