import "server-only";

import { createClient } from "@supabase/supabase-js";
import { cache } from "react";
import type { Database } from "@/types/database.types";
import { getSupabaseConfig } from "./config";

// The generator marks these nullable PostgreSQL arguments as non-nullable.
type PublicDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "get_visible_ad_positions"> & {
      get_visible_ad_positions: {
        Args: {
          p_page: string;
          p_category_id: string | null;
          p_state_id: number | null;
          p_region_id?: string | null;
        };
        Returns: Database["public"]["Functions"]["get_visible_ad_positions"]["Returns"];
      };
    };
  };
};

function publicClient() {
  const { url, publishableKey } = getSupabaseConfig();
  return createClient<PublicDatabase>(url, publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

export const getLocations = cache(async () => {
  const supabase = publicClient();
  const [regions, states, cities, regionStates] = await Promise.all([
    supabase.from("regional_groups").select("id, name").order("name"),
    supabase.from("states").select("id, name").order("name"),
    supabase.from("cities").select("id, name, state_id").order("name"),
    supabase.from("regional_group_states").select("region_id, state_id"),
  ]);
  if (regions.error || states.error || cities.error || regionStates.error) {
    throw new Error("Unable to load locations.", {
      cause: regions.error ?? states.error ?? cities.error ?? regionStates.error,
    });
  }
  return {
    regions: regions.data,
    states: states.data,
    cities: cities.data,
    regionStates: regionStates.data,
  };
});

export type Locations = Awaited<ReturnType<typeof getLocations>>;

export async function getHomeData(regionId: string | null, stateId: number | null) {
  const supabase = publicClient();
  const today = new Intl.DateTimeFormat("en-CA", {
    timeZone: "America/New_York",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
  const [categories, events, ads] = await Promise.all([
    supabase.from("categories").select("id, name, slug, description").order("sort_order").order("name"),
    supabase.from("events").select("id, title, start_date, venue_name, city_id, state_id, region_id, is_nationwide")
      .eq("content_status", "published").gte("start_date", today).order("start_date"),
    supabase.rpc("get_visible_ad_positions", {
      p_page: "homepage",
      p_category_id: null,
      p_state_id: stateId,
      p_region_id: regionId,
    }),
  ]);
  if (categories.error || events.error || ads.error) {
    throw new Error("Unable to load homepage content.", {
      cause: categories.error ?? events.error ?? ads.error,
    });
  }
  return { categories: categories.data, events: events.data, ads: ads.data };
}
