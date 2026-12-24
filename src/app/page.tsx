import { Suspense } from "react";
import { Advertising } from "@/components/advertising";
import { CategoryGrid } from "@/components/category-grid";
import { EventCards } from "@/components/event-cards";
import { HeritageBanner } from "@/components/heritage-banner";
import { LocationLink } from "@/components/location-link";
import { PublicPageFrame } from "@/components/public-page-frame";
import { eventMatchesLocation } from "@/lib/events";
import { getLocationSelection, type SearchParams } from "@/lib/location";
import { getHomeData, getLocations } from "@/lib/supabase/public-data";

const fixedPositions = [1, 2].map((number) => ({
  kind: "top_banner" as const, number,
  coverage: number === 1 ? "Nationwide or regional" as const : "Regional only" as const,
}));
const rotatingPositions = [3, 4].map((number) => ({
  kind: "top_banner" as const, number,
  coverage: number === 3 ? "Nationwide or regional" as const : "Regional only" as const,
}));

async function HomeContent({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const params = await searchParams;
  const locations = await getLocations();
  const { invalid: invalidLocation, regionId, stateId, city: selectedCity } = getLocationSelection(params, locations);
  const preview = process.env.NODE_ENV === "development" && params.preview === "1";
  const { categories, events, ads } = await getHomeData(regionId, stateId);
  const visibleEvents = events.filter((event) =>
    eventMatchesLocation(event, locations, regionId, stateId, selectedCity?.id ?? null),
  ).slice(0, 3);

  return (
    <PublicPageFrame ads={ads} preview={preview} invalidLocation={invalidLocation} regionId={regionId}
      stateId={stateId} cityId={selectedCity?.id ?? null} pathname="/" centerBanner={<HeritageBanner compact />}
      topAds={
        <>
          <Advertising ads={ads} positions={fixedPositions} preview={preview} className="top-ads fixed-ads" />
          <Advertising ads={ads} positions={rotatingPositions} preview={preview} className="top-ads rotating-ads" />
        </>
      }>
      <section className="events-section" id="events">
        <div className="section-heading">
          <h2>Upcoming events</h2>
          <LocationLink className="text-link" href="/events">View all events <span aria-hidden="true">→</span></LocationLink>
        </div>
        <EventCards events={visibleEvents} locations={locations} previewEmpty={preview} />
      </section>

      <section className="directory-section" id="directory">
        <div className="section-heading">
          <h2>Business directory</h2>
          <LocationLink className="text-link" href="/directory">View directory <span aria-hidden="true">→</span></LocationLink>
        </div>
        <CategoryGrid categories={categories} />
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
