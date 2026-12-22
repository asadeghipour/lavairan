import Link from "next/link";
import { Suspense } from "react";
import { AdRefresh } from "@/components/ad-refresh";
import { Advertising } from "@/components/advertising";
import { getHomeData, getLocations } from "@/lib/supabase/public-data";

const fixedPositions = [1, 2].map((number) => ({ kind: "top_banner" as const, number }));
const rotatingPositions = [3, 4].map((number) => ({ kind: "top_banner" as const, number }));
const leftPositions = [1, 2, 3, 4].map((number) => ({ kind: "left_sidebar" as const, number }));
const rightPositions = [1, 2, 3, 4].map((number) => ({ kind: "right_sidebar" as const, number }));

const categoryIcons: Record<string, string> = {
  medical: "✚", dental: "✧", legal: "⚖", accounting: "▤",
  "medical-billing-services": "⊞", technology: "⌘", "real-estate": "⌂",
  restaurants: "♨", retail: "◇", travel: "✈", insurance: "◈",
  automotive: "◉", education: "✎", "beauty-and-wellness": "✿",
  "home-services": "⌁", "other-services": "✦",
};

type SearchParams = { [key: string]: string | string[] | undefined };

async function HomeContent({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const params = await searchParams;
  const locations = await getLocations();
  const region = locations.regions.find((item) => item.id === params.region);
  const state = locations.states.find((item) => String(item.id) === params.state);
  const city = locations.cities.find((item) => item.id === params.city && item.state_id === state?.id);
  const invalidLocation = Boolean(
    (params.region && (!region || params.state)) ||
    (params.state && !state) ||
    (params.city && !city),
  );
  const regionId = !invalidLocation ? region?.id ?? null : null;
  const stateId = !invalidLocation ? state?.id ?? null : null;
  const selectedCity = !invalidLocation ? city : undefined;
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
  const previewQuery = new URLSearchParams();
  if (regionId) previewQuery.set("region", regionId);
  if (stateId) previewQuery.set("state", String(stateId));
  if (selectedCity) previewQuery.set("city", selectedCity.id);
  if (!preview) previewQuery.set("preview", "1");
  const previewHref = previewQuery.toString() ? `/?${previewQuery}` : "/";

  return (
    <main>
      <AdRefresh />
      <section className="hero" aria-label="Welcome to LavaIran">
        <div className="hero-inner">
          <h1>Welcome to LavaIran</h1>
          <p>Connecting Iranian communities across the United States.</p>
        </div>
      </section>

      <div className="page-wrap">
        {process.env.NODE_ENV === "development" && (
          <div className="preview-bar">
            <span>{preview ? "Development preview: vacant advertising positions are visible." : "Development tools"}</span>
            <Link href={previewHref}>{preview ? "Exit layout preview" : "Preview all ad positions"} →</Link>
          </div>
        )}
        {invalidLocation && <p className="location-notice" role="status">That location selection is unavailable. Showing nationwide content.</p>}
        <div className="content-layout">
          <Advertising ads={ads} positions={leftPositions} preview={preview} className="side-ads left-ads" />
          <div className="main-content">
            <Advertising ads={ads} positions={fixedPositions} preview={preview} className="top-ads fixed-ads" />
            <Advertising ads={ads} positions={rotatingPositions} preview={preview} className="top-ads rotating-ads" />
            <section className="directory-section" id="directory">
              <div className="section-heading">
                <h2>Business directory</h2>
                <Link className="text-link" href="/directory">View directory <span aria-hidden="true">→</span></Link>
              </div>
              {categories.length ? (
                <div className="category-grid">
                  {categories.map((category) => (
                    <Link className="category-card" href={`/directory?category=${encodeURIComponent(category.slug)}`} key={category.id}>
                      <span className="category-icon" aria-hidden="true">{categoryIcons[category.slug] ?? "✦"}</span>
                      <span className="category-name">{category.name}</span>
                    </Link>
                  ))}
                </div>
              ) : <p className="empty-state">No categories are available right now.</p>}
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
          </div>
          <Advertising ads={ads} positions={rightPositions} preview={preview} className="side-ads right-ads" />
        </div>
      </div>
    </main>
  );
}

export default function Home({ searchParams }: { searchParams: Promise<SearchParams> }) {
  return (
    <Suspense fallback={<main className="page-wrap">Loading community content…</main>}>
      <HomeContent searchParams={searchParams} />
    </Suspense>
  );
}
