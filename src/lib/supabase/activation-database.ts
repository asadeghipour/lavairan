import type { Database } from "@/types/database.types";

export type AgreementKind = "customer_agreement" | "terms_of_service" | "privacy_policy";
export type CurrentAgreement = { id: string; kind: AgreementKind; version: string };

export type ActivationDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Tables" | "Functions"> & {
    Tables: Database["public"]["Tables"] & {
      agreement_documents: {
        Row: { id: string; kind: AgreementKind; version: string; body: string; published_at: string; published_by: string };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Functions: Database["public"]["Functions"] & {
      current_agreements: { Args: Record<PropertyKey, never>; Returns: CurrentAgreement[] };
      invited_customer_eligible: { Args: Record<PropertyKey, never>; Returns: boolean };
      publish_agreement: { Args: { p_kind: string; p_version: string; p_body: string }; Returns: string };
      activate_invited_customer: {
        Args: { p_agreed: boolean; p_customer_agreement: string; p_terms_of_service: string; p_privacy_policy: string };
        Returns: undefined;
      };
    };
  };
};
