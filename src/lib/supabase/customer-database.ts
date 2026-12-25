import type { Database } from "@/types/database.types";

export type CustomerDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "customer_session_ready" | "save_customer_business" | "save_customer_event"> & {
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
    };
  };
};
