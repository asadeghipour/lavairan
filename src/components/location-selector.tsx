"use client";

import { usePathname, useRouter, useSearchParams } from "next/navigation";
import type { Locations } from "@/lib/supabase/public-data";

export function LocationSelector({ locations }: { locations: Locations }) {
  const params = useSearchParams();
  const pathname = usePathname();
  const router = useRouter();
  const region = locations.regions.find((item) => item.id === params.get("region"))?.id ?? "";
  const state = locations.states.find((item) => String(item.id) === params.get("state"))?.id;
  const city = locations.cities.find(
    (item) => item.id === params.get("city") && item.state_id === state,
  )?.id ?? "";

  function change(key: "region" | "state" | "city", value: string) {
    const next = new URLSearchParams(params.toString());
    if (value) next.set(key, value);
    else next.delete(key);
    if (key === "region") {
      next.delete("state");
      next.delete("city");
    } else if (key === "state") {
      next.delete("region");
      next.delete("city");
    }
    const query = next.toString();
    router.push(query ? `${pathname}?${query}` : pathname, { scroll: false });
  }

  return (
    <section className="location-strip" aria-label="Choose your location">
      <div className="location-inner">
        <div className="location-fields">
          <label>
            <span>Region</span>
            <select value={region} onChange={(event) => change("region", event.target.value)}>
              <option value="">All regions</option>
              {locations.regions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
          </label>
          <label>
            <span>State</span>
            <select value={state ?? ""} onChange={(event) => change("state", event.target.value)}>
              <option value="">All states</option>
              {locations.states.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
          </label>
          <label>
            <span>City</span>
            <select value={city} disabled={!state} onChange={(event) => change("city", event.target.value)}>
              <option value="">{state ? "All cities" : "Choose a state first"}</option>
              {locations.cities.filter((item) => item.state_id === state).map((item) => (
                <option key={item.id} value={item.id}>{item.name}</option>
              ))}
            </select>
          </label>
        </div>
      </div>
    </section>
  );
}
