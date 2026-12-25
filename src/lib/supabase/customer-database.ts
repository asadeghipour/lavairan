import type { Database } from "@/types/database.types";

export type CustomerDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "customer_session_ready" | "save_customer_business"> & {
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
    };
  };
};
