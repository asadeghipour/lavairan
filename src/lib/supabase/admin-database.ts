import type { Database, Json } from "@/types/database.types";

type ApplicationTable = Database["public"]["Tables"]["customer_applications"];

export type AdminDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables" | "Functions"> & {
    Tables: Omit<Database["public"]["Tables"],
      "customer_applications" | "ad_payment_attempts" | "ad_payment_methods" |
      "ad_payment_webhook_events" | "ad_size_requirements"> & {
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
      ad_size_requirements: {
        Row: {
          ad_size: Database["public"]["Enums"]["ad_size"];
          width_px: number;
          height_px: number;
          updated_at: string;
          updated_by: string;
        };
        Insert: {
          ad_size: Database["public"]["Enums"]["ad_size"];
          width_px: number;
          height_px: number;
          updated_at?: string;
          updated_by: string;
        };
        Update: {
          ad_size?: Database["public"]["Enums"]["ad_size"];
          width_px?: number;
          height_px?: number;
          updated_at?: string;
          updated_by?: string;
        };
        Relationships: [];
      };
    };
    Functions: Omit<Database["public"]["Functions"],
      "review_customer_application" | "start_customer_invitation" |
      "record_customer_invitation_failure" | "finalize_ad_payment" |
      "get_due_ad_renewals" | "stop_ad_auto_renewal" |
      "admin_set_ad_size_requirement" | "admin_configure_ad_position" |
      "admin_set_advertising_monthly_price" | "admin_set_advertising_annual_discount" |
      "admin_search_customer_accounts" | "admin_get_customer_account" |
      "admin_start_customer_support" | "admin_get_customer_support" |
      "admin_end_customer_support" | "admin_save_customer_business" |
      "admin_save_customer_event" | "admin_save_customer_ad_draft" |
      "admin_attach_customer_business_logo" | "admin_attach_customer_event_image" |
      "admin_attach_customer_ad_draft_image" |
      "admin_suspend_customer_account" | "admin_reactivate_customer_account" |
      "admin_suspend_customer_content" | "admin_reactivate_customer_content" |
      "admin_grant_complimentary_advertising" | "admin_get_customer_payment_reconciliation" |
      "admin_get_customer_lifecycle_history" | "admin_flag_customer_payment" |
      "admin_resolve_customer_payment_flag"> & {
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
      admin_set_ad_size_requirement: {
        Args: {
          p_ad_size: Database["public"]["Enums"]["ad_size"];
          p_width_px: number;
          p_height_px: number;
          p_reason: string;
        };
        Returns: undefined;
      };
      admin_configure_ad_position: {
        Args: {
          p_position_id: number;
          p_enabled: boolean;
          p_ad_size: Database["public"]["Enums"]["ad_size"] | null;
          p_reason: string;
        };
        Returns: undefined;
      };
      admin_set_advertising_monthly_price: {
        Args: {
          p_page: string;
          p_position_type: string;
          p_ad_size: Database["public"]["Enums"]["ad_size"];
          p_coverage: string;
          p_strategy: Database["public"]["Enums"]["ad_rotation_strategy"];
          p_price_cents: number;
          p_reason: string;
        };
        Returns: string;
      };
      admin_set_advertising_annual_discount: {
        Args: { p_discount_basis_points: number; p_reason: string };
        Returns: undefined;
      };
      admin_search_customer_accounts: {
        Args: { p_query: string };
        Returns: {
          customer_user_id: string;
          full_name: string | null;
          email: string;
          account_status: string;
          deletion_state: string | null;
          created_at: string;
        }[];
      };
      admin_get_customer_account: {
        Args: { p_customer_id: string };
        Returns: {
          customer_user_id: string;
          full_name: string | null;
          email: string;
          phone: string | null;
          account_status: string;
          deletion_state: string | null;
          created_at: string;
        }[];
      };
      admin_start_customer_support: {
        Args: { p_customer_id: string; p_reason: string };
        Returns: string;
      };
      admin_get_customer_support: {
        Args: { p_support_session_id: string };
        Returns: {
          support_session_id: string;
          customer_user_id: string;
          customer_full_name: string | null;
          customer_email: string;
          customer_phone: string | null;
          account_status: string;
          deletion_state: string | null;
          admin_user_id: string;
          admin_full_name: string | null;
          reason: string;
          expires_at: string;
          can_manage: boolean;
        }[];
      };
      admin_end_customer_support: {
        Args: { p_support_session_id: string };
        Returns: undefined;
      };
      admin_save_customer_business: {
        Args: {
          p_support_session_id: string;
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
      admin_save_customer_event: {
        Args: {
          p_support_session_id: string;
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
      admin_save_customer_ad_draft: {
        Args: {
          p_support_session_id: string;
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
      admin_attach_customer_business_logo: {
        Args: { p_support_session_id: string; p_business_id: string; p_storage_path: string };
        Returns: undefined;
      };
      admin_attach_customer_event_image: {
        Args: { p_support_session_id: string; p_event_id: string; p_storage_path: string };
        Returns: undefined;
      };
      admin_attach_customer_ad_draft_image: {
        Args: { p_support_session_id: string; p_ad_id: string };
        Returns: string;
      };
      admin_suspend_customer_account: {
        Args: {
          p_customer_user_id: string;
          p_reason: string;
          p_serious_violation?: boolean;
        };
        Returns: Json;
      };
      admin_reactivate_customer_account: {
        Args: { p_customer_user_id: string; p_reason: string };
        Returns: Json;
      };
      admin_suspend_customer_content: {
        Args: { p_resource_type: string; p_resource_id: string; p_reason: string };
        Returns: Json;
      };
      admin_reactivate_customer_content: {
        Args: { p_resource_type: string; p_resource_id: string; p_reason: string };
        Returns: Json;
      };
      admin_grant_complimentary_advertising: {
        Args: {
          p_ad_id: string;
          p_position_id: number;
          p_starts_at: string;
          p_expires_at: string;
          p_reason: string;
        };
        Returns: Json;
      };
      admin_get_customer_payment_reconciliation: {
        Args: { p_customer_id: string };
        Returns: {
          payment_attempt_id: string;
          operation: string;
          payment_status: string;
          amount_cents: number;
          currency: string;
          created_at: string;
          completed_at: string | null;
          flag_id: string | null;
          flag_type: string | null;
          flag_reason: string | null;
          flagged_at: string | null;
          resolved_at: string | null;
          resolution_note: string | null;
        }[];
      };
      admin_get_customer_lifecycle_history: {
        Args: { p_customer_id: string };
        Returns: {
          record_kind: string;
          record_id: string;
          resource_type: string;
          resource_id: string | null;
          action: string;
          reason: string | null;
          created_at: string;
          released_at: string | null;
          details: Json;
        }[];
      };
      admin_flag_customer_payment: {
        Args: { p_payment_attempt_id: string; p_flag_type: string; p_reason: string };
        Returns: string;
      };
      admin_resolve_customer_payment_flag: {
        Args: { p_flag_id: string; p_resolution_note: string };
        Returns: undefined;
      };
    };
  };
};
