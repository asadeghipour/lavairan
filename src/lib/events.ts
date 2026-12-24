import type { Locations, PublicEvent } from "@/lib/supabase/public-data";

export function eventMatchesLocation(
  event: PublicEvent,
  locations: Locations,
  regionId: string | null,
  stateId: number | null,
  cityId: string | null,
) {
  if ((!regionId && !stateId) || event.is_nationwide) return true;
  const eventState = event.state_id ?? locations.cities.find((city) => city.id === event.city_id)?.state_id;
  if (regionId) {
    return event.region_id === regionId || (eventState !== undefined && locations.regionStates.some(
      (item) => item.region_id === regionId && item.state_id === eventState,
    ));
  }
  if (event.region_id && locations.regionStates.some(
    (item) => item.region_id === event.region_id && item.state_id === stateId,
  )) return true;
  if (cityId && event.city_id) return event.city_id === cityId;
  return eventState === stateId;
}

export function eventLocation(event: PublicEvent, locations: Locations) {
  const city = locations.cities.find((item) => item.id === event.city_id);
  const state = locations.states.find((item) => item.id === (event.state_id ?? city?.state_id));
  const region = locations.regions.find((item) => item.id === event.region_id);
  return [event.venue_name, city?.name, state?.name ?? region?.name].filter(Boolean).join(" · ")
    || (event.is_nationwide ? "Nationwide" : "Location not specified");
}

export function eventDate(date: string, options: Intl.DateTimeFormatOptions) {
  return new Date(`${date}T12:00:00Z`).toLocaleDateString("en-US", { ...options, timeZone: "UTC" });
}

export function eventSoldOut(event: PublicEvent) {
  return "sold_out" in event && event.sold_out === true;
}

export function eventTicketUrl(event: PublicEvent) {
  return "ticket_url" in event && typeof event.ticket_url === "string" ? event.ticket_url : null;
}

export function eventTimeZone(event: PublicEvent) {
  return "event_timezone" in event && typeof event.event_timezone === "string"
    ? event.event_timezone : "America/New_York";
}

export function eventIsUpcoming(event: PublicEvent, now = new Date()) {
  if ("ends_at" in event && typeof event.ends_at === "string") {
    const end = Date.parse(event.ends_at);
    if (!Number.isFinite(end)) throw new Error("Invalid event expiration timestamp.");
    return now.getTime() < end;
  }
  const formatter = new Intl.DateTimeFormat("en-US", {
    timeZone: eventTimeZone(event), year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  });
  const localTimestamp = (time: number) => {
    const parts = formatter.formatToParts(new Date(time));
    const part = (type: Intl.DateTimeFormatPartTypes) => {
      const value = parts.find((item) => item.type === type)?.value;
      if (!value) throw new Error(`Missing ${type} while calculating event expiration.`);
      return Number(value);
    };
    return Date.UTC(part("year"), part("month") - 1, part("day"),
      part("hour"), part("minute"), part("second"));
  };
  const [year, month, day] = (event.end_date ?? event.start_date).split("-").map(Number);
  const [hours, minutes, seconds = 0] = (event.end_time ?? "24:00:00").split(":").map(Number);
  const wallTime = Date.UTC(year, month - 1, day, hours, minutes, 0) + seconds * 1_000;
  const offsets = new Set<number>();
  for (const delta of [-36, -12, 0, 12, 36]) {
    const sample = Math.floor((wallTime + delta * 3_600_000) / 1_000) * 1_000;
    offsets.add(localTimestamp(sample) - sample);
  }
  const candidates = [...offsets].map((offset) => wallTime - offset);
  const exact = candidates.filter((candidate) =>
    localTimestamp(candidate) === Math.floor(wallTime / 1_000) * 1_000,
  );
  // PostgreSQL resolves repeated local times to the later occurrence.
  if (exact.length) return now.getTime() < Math.max(...exact);
  const afterGap = candidates.map((candidate) => ({ candidate, local: localTimestamp(candidate) }))
    .filter((item) => item.local > wallTime).sort((a, b) => a.local - b.local);
  if (!afterGap.length) throw new Error("Unable to resolve event expiration time.");
  return now.getTime() < afterGap[0].candidate;
}
