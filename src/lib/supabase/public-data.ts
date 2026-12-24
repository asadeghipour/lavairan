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

export const getCategories = cache(async () => {
  const { data, error } = await publicClient().from("categories")
    .select("id, name, slug, description").order("sort_order").order("name");
  if (error) throw new Error("Unable to load categories.", { cause: error });
  return data;
});

export async function getCategory(slug: string) {
  const { data, error } = await publicClient().from("categories")
    .select("id, name, slug, description").eq("slug", slug).maybeSingle();
  if (error) throw new Error("Unable to load category.", { cause: error });
  return data;
}

export async function getDirectoryAds(
  page: "directory" | "category",
  categoryId: string | null,
  regionId: string | null,
  stateId: number | null,
) {
  const { data, error } = await publicClient().rpc("get_visible_ad_positions", {
    p_page: page,
    p_category_id: categoryId,
    p_state_id: stateId,
    p_region_id: regionId,
  });
  if (error) throw new Error("Unable to load directory advertising.", { cause: error });
  return data;
}

export async function getCategoryListings(
  categoryId: string,
  locations: Locations,
  regionId: string | null,
  stateId: number | null,
  cityId: string | null,
) {
  const supabase = publicClient();
  const stateIds = regionId
    ? locations.regionStates.filter((item) => item.region_id === regionId).map((item) => item.state_id)
    : stateId !== null ? [stateId] : [];
  if (regionId && !stateIds.length) throw new Error("The selected region has no states.");
  const pageSize = 200;
  const listings = [];

  for (const cityFallback of stateIds.length && !cityId ? [false, true] : [false]) {
    let offset = 0;
    let total = 0;
    do {
      let query = supabase.from("business_listings")
        .select(cityFallback
          ? "id, tier, business_id, businesses!inner(id, name, description, website_url, phone, email, street_address, city_id, state_id, zip_code, content_status, business_categories!inner(category_id), cities!inner(state_id))"
          : "id, tier, business_id, businesses!inner(id, name, description, website_url, phone, email, street_address, city_id, state_id, zip_code, content_status, business_categories!inner(category_id))",
        { count: "exact" })
        .eq("content_status", "published")
        .eq("businesses.content_status", "published")
        .eq("businesses.business_categories.category_id", categoryId)
        .order("tier", { ascending: false })
        .order("business_id");
      if (cityId) {
        query = query.eq("businesses.city_id", cityId);
      } else if (cityFallback) {
        query = query.is("businesses.state_id", null).in("businesses.cities.state_id", stateIds);
      } else if (stateIds.length) {
        query = query.in("businesses.state_id", stateIds);
      }

      const { data, error, count } = await query.range(offset, offset + pageSize - 1);
      if (error) throw new Error("Unable to load business listings.", { cause: error });
      if (count === null) throw new Error("Unable to determine the number of business listings.");
      if (!data.length && offset < count) throw new Error("Business listing pagination stopped before all results were loaded.");
      listings.push(...data);
      offset += data.length;
      total = count;
    } while (offset < total);
  }

  return listings.sort((a, b) => {
    if (a.tier !== b.tier) return a.tier === "premium" ? -1 : 1;
    return a.business_id < b.business_id ? -1 : a.business_id > b.business_id ? 1 : 0;
  });
}

export type CategoryListing = Awaited<ReturnType<typeof getCategoryListings>>[number];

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
