import type { Locations } from "@/lib/supabase/public-data";

export type SearchParams = { [key: string]: string | string[] | undefined };

export function getLocationSelection(params: SearchParams, locations: Locations) {
  const region = locations.regions.find((item) => item.id === params.region);
  const state = locations.states.find((item) => String(item.id) === params.state);
  const city = locations.cities.find((item) => item.id === params.city && item.state_id === state?.id);
  const invalid = Boolean(
    (params.region && (!region || params.state)) ||
    (params.state && !state) ||
    (params.city && !city),
  );

  return {
    invalid,
    regionId: !invalid ? region?.id ?? null : null,
    stateId: !invalid ? state?.id ?? null : null,
    city: !invalid ? city : undefined,
  };
}
