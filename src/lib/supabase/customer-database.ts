import type { Database } from "@/types/database.types";

export type CustomerDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Database["public"]["Functions"] & {
      customer_session_ready: { Args: Record<PropertyKey, never>; Returns: boolean };
    };
  };
};
