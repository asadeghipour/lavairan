import { Suspense } from "react";
import { DirectoryFrame } from "@/components/directory-frame";
import { EventCards } from "@/components/event-cards";
import { eventMatchesLocation } from "@/lib/events";
import { getLocationSelection, type SearchParams } from "@/lib/location";
import { getDirectoryAds, getEvents, getLocations } from "@/lib/supabase/public-data";

async function EventsContent({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const [query, locations] = await Promise.all([searchParams, getLocations()]);
  const { invalid, regionId, stateId, city } = getLocationSelection(query, locations);
  const [events, ads] = await Promise.all([getEvents(), getDirectoryAds("events", null, regionId, stateId)]);
  const visibleEvents = events.filter((event) =>
    eventMatchesLocation(event, locations, regionId, stateId, city?.id ?? null),
  );
  return (
    <DirectoryFrame ads={ads} preview={process.env.NODE_ENV === "development" && query.preview === "1"}
      invalidLocation={invalid} regionId={regionId} stateId={stateId} cityId={city?.id ?? null} pathname="/events">
      <section className="events-section">
        <div className="section-heading"><h2>Upcoming events</h2></div>
        <EventCards events={visibleEvents} locations={locations} />
      </section>
    </DirectoryFrame>
  );
}

export default function EventsPage(props: { searchParams: Promise<SearchParams> }) {
  return <Suspense fallback={<main className="page-wrap">Loading events…</main>}><EventsContent {...props} /></Suspense>;
}
