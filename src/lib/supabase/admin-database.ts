import type { Database, Json } from "@/types/database.types";

type ApplicationTable = Database["public"]["Tables"]["customer_applications"];

export type AdminDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables" | "Functions"> & {
    Tables: Omit<Database["public"]["Tables"], "customer_applications"> & {
      customer_applications: Omit<ApplicationTable, "Row"> & {
        Row: ApplicationTable["Row"] & {
          reviewed_by: string | null;
          reviewed_at: string | null;
          review_reason: string | null;
          invitation_state: "not_started" | "sending" | "sent" | "retryable" | "uncertain";
        };
      };
    };
    Functions: Database["public"]["Functions"] & {
      review_customer_application: {
        Args: { p_application_id: string; p_decision: string; p_reason: string };
        Returns: undefined;
      };
      start_customer_invitation: {
        Args: { p_application_id: string };
        Returns: Json;
      };
      record_customer_invitation_failure: {
        Args: { p_application_id: string; p_nonce: string; p_error_code: string };
        Returns: undefined;
      };
    };
  };
};
