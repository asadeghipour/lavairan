import Link from "next/link";
import { Suspense } from "react";
import { Advertising } from "@/components/advertising";
import { CategoryGrid } from "@/components/category-grid";
import { LocationLink } from "@/components/location-link";
import { PublicPageFrame } from "@/components/public-page-frame";
import { getLocationSelection, type SearchParams } from "@/lib/location";
import { getHomeData, getLocations } from "@/lib/supabase/public-data";

const fixedPositions = [1, 2].map((number) => ({ kind: "top_banner" as const, number }));
const rotatingPositions = [3, 4].map((number) => ({ kind: "top_banner" as const, number }));

async function HomeContent({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const params = await searchParams;
  const locations = await getLocations();
  const { invalid: invalidLocation, regionId, stateId, city: selectedCity } = getLocationSelection(params, locations);
  const preview = process.env.NODE_ENV === "development" && params.preview === "1";
  const { categories, events, ads } = await getHomeData(regionId, stateId);
  const regionStateIds = locations.regionStates
    .filter((item) => item.region_id === regionId)
    .map((item) => item.state_id);
  const visibleEvents = events.filter((event) => {
    if (!regionId && !stateId) return true;
    if (event.is_nationwide) return true;
    if (regionId) {
      const eventState = event.state_id ?? locations.cities.find((item) => item.id === event.city_id)?.state_id;
      return event.region_id === regionId || (eventState !== undefined && regionStateIds.includes(eventState));
    }

    if (event.region_id && locations.regionStates.some((item) => item.region_id === event.region_id && item.state_id === stateId)) return true;
    if (selectedCity && event.city_id) return event.city_id === selectedCity.id;
    return event.state_id === stateId || locations.cities.some((item) => item.id === event.city_id && item.state_id === stateId);
  }).slice(0, 4);

  return (
    <PublicPageFrame ads={ads} preview={preview} invalidLocation={invalidLocation} regionId={regionId}
      stateId={stateId} cityId={selectedCity?.id ?? null} pathname="/"
      topAds={
        <>
          <Advertising ads={ads} positions={fixedPositions} preview={preview} className="top-ads fixed-ads" />
          <Advertising ads={ads} positions={rotatingPositions} preview={preview} className="top-ads rotating-ads" />
        </>
      }>
      <section className="directory-section" id="directory">
        <div className="section-heading">
          <h2>Business directory</h2>
          <LocationLink className="text-link" href="/directory">View directory <span aria-hidden="true">→</span></LocationLink>
        </div>
        <CategoryGrid categories={categories} />
      </section>

      <section className="events-section" id="events">
        <div className="section-heading">
          <h2>Upcoming events</h2>
          <Link className="text-link" href="/events">View all events <span aria-hidden="true">→</span></Link>
        </div>
        {visibleEvents.length ? (
          <div className="events-grid">
            {visibleEvents.map((event) => {
              const date = new Date(`${event.start_date}T12:00:00Z`);
              const eventCity = locations.cities.find((item) => item.id === event.city_id);
              const eventState = locations.states.find((item) => item.id === (event.state_id ?? eventCity?.state_id));
              const location = [event.venue_name, eventCity?.name, eventState?.name].filter(Boolean).join(" · ");
              return (
                <Link className="event-card" href={`/events/${event.id}`} key={event.id}>
                  <time dateTime={event.start_date} className="event-date"><span>{date.toLocaleDateString("en-US", { month: "short", timeZone: "UTC" })}</span><strong>{date.getUTCDate()}</strong></time>
                  <span><strong>{event.title}</strong><small>{location || (event.is_nationwide ? "Nationwide" : "Community event")}</small></span>
                  <span className="event-arrow" aria-hidden="true">↗</span>
                </Link>
              );
            })}
          </div>
        ) : (
          <div className="empty-events"><span aria-hidden="true">✦</span><div><strong>More to come.</strong><p>There are no upcoming events for this location yet. Check back soon.</p></div></div>
        )}
      </section>
    </PublicPageFrame>
  );
}

export default function Home({ searchParams }: { searchParams: Promise<SearchParams> }) {
  return (
    <Suspense fallback={<main className="page-wrap">Loading community content…</main>}>
      <HomeContent searchParams={searchParams} />
    </Suspense>
  );
}
