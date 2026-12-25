import type { Database, Json } from "@/types/database.types";

type ApplicationTable = Database["public"]["Tables"]["customer_applications"];

export type AdminDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables" | "Functions"> & {
    Tables: Omit<Database["public"]["Tables"],
      "customer_applications" | "ad_payment_attempts" | "ad_payment_methods" |
      "ad_payment_webhook_events"> & {
      customer_applications: Omit<ApplicationTable, "Row"> & {
        Row: ApplicationTable["Row"] & {
          reviewed_by: string | null;
          reviewed_at: string | null;
          review_reason: string | null;
          invitation_state: "not_started" | "sending" | "sent" | "retryable" | "uncertain";
        };
      };
      ad_payment_attempts: {
        Row: {
          id: string;
          purchase_id: string;
          subscription_id: string | null;
          owner_id: string;
          provider: string;
          operation: string;
          status: string;
          amount_cents: number;
          currency: string;
          invoice_number: string;
          idempotency_key: string;
          customer_ip: string | null;
          checkout_token: string | null;
          secret_token: string | null;
          session_expires_at: string | null;
          provider_transaction_id: string | null;
          provider_status: string | null;
          card_brand: string | null;
          card_last_four: string | null;
          failure_code: string | null;
          created_at: string;
          updated_at: string;
          completed_at: string | null;
        };
        Insert: {
          id?: string;
          purchase_id: string;
          subscription_id?: string | null;
          owner_id: string;
          provider: string;
          operation: string;
          status: string;
          amount_cents: number;
          currency: string;
          invoice_number: string;
          idempotency_key: string;
          customer_ip?: string | null;
          checkout_token?: string | null;
          secret_token?: string | null;
          session_expires_at?: string | null;
          provider_transaction_id?: string | null;
          provider_status?: string | null;
          card_brand?: string | null;
          card_last_four?: string | null;
          failure_code?: string | null;
          created_at?: string;
          updated_at?: string;
          completed_at?: string | null;
        };
        Update: Partial<AdminDatabase["public"]["Tables"]["ad_payment_attempts"]["Insert"]>;
        Relationships: [];
      };
      ad_payment_methods: {
        Row: {
          owner_id: string;
          provider: string;
          customer_code: string | null;
          card_token: string;
          card_brand: string | null;
          card_last_four: string | null;
          customer_ip: string;
          updated_at: string;
        };
        Insert: {
          owner_id: string;
          provider: string;
          customer_code?: string | null;
          card_token: string;
          card_brand?: string | null;
          card_last_four?: string | null;
          customer_ip: string;
          updated_at?: string;
        };
        Update: Partial<AdminDatabase["public"]["Tables"]["ad_payment_methods"]["Insert"]>;
        Relationships: [];
      };
      ad_payment_webhook_events: {
        Row: {
          id: string;
          provider: string;
          event_id: string;
          event_type: string;
          transaction_id: string | null;
          outcome: string;
          received_at: string;
        };
        Insert: {
          id?: string;
          provider: string;
          event_id: string;
          event_type: string;
          transaction_id?: string | null;
          outcome: string;
          received_at?: string;
        };
        Update: Partial<AdminDatabase["public"]["Tables"]["ad_payment_webhook_events"]["Insert"]>;
        Relationships: [];
      };
    };
    Functions: Omit<Database["public"]["Functions"],
      "review_customer_application" | "start_customer_invitation" |
      "record_customer_invitation_failure" | "finalize_ad_payment" |
      "get_due_ad_renewals" | "stop_ad_auto_renewal"> & {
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
      finalize_ad_payment: {
        Args: {
          p_attempt_id: string;
          p_transaction_id: string;
          p_transaction_status: string;
          p_transaction_type: string;
          p_invoice_number: string;
          p_amount_cents: number;
          p_currency: string;
          p_card_token: string | null;
          p_customer_code: string | null;
          p_card_brand: string | null;
          p_card_last_four: string | null;
        };
        Returns: Json;
      };
      get_due_ad_renewals: {
        Args: Record<PropertyKey, never>;
        Returns: { subscription_id: string; purchase_id: string | null }[];
      };
      stop_ad_auto_renewal: {
        Args: { p_subscription_id: string };
        Returns: undefined;
      };
    };
  };
};
