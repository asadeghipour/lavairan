import { Suspense } from "react";
import { notFound } from "next/navigation";
import { DirectoryFrame } from "@/components/directory-frame";
import { LocationLink } from "@/components/location-link";
import { eventDate, eventLocation, eventSoldOut, eventTicketUrl, eventTimeZone } from "@/lib/events";
import { getLocationSelection, type SearchParams } from "@/lib/location";
import { safeWebUrl } from "@/lib/safe-web-url";
import { eventImageUrl } from "@/lib/event-image-url";
import { getDirectoryAds, getEvent, getLocations } from "@/lib/supabase/public-data";

async function EventContent({ params, searchParams }: {
  params: Promise<{ id: string }>;
  searchParams: Promise<SearchParams>;
}) {
  const [{ id }, query, locations] = await Promise.all([params, searchParams, getLocations()]);
  const event = await getEvent(id);
  if (!event) notFound();
  const { invalid, regionId, stateId, city } = getLocationSelection(query, locations);
  const ads = await getDirectoryAds("events", null, regionId, stateId);
  const image = eventImageUrl(event.image_url);
  const ticket = safeWebUrl(eventTicketUrl(event));
  return (
    <DirectoryFrame ads={ads} preview={process.env.NODE_ENV === "development" && query.preview === "1"}
      invalidLocation={invalid} regionId={regionId} stateId={stateId} cityId={city?.id ?? null}
      pathname={`/events/${encodeURIComponent(id)}`}>
      <article className="event-detail">
        <LocationLink className="text-link" href="/events">All events ←</LocationLink>
        <h2>{event.title}</h2>
        {image && (
          // eslint-disable-next-line @next/next/no-img-element
          <img className="event-detail-image" src={image} alt={event.title} referrerPolicy="no-referrer" />
        )}
        <p><strong>Date:</strong> {eventDate(event.start_date, { dateStyle: "long" })}
          {event.end_date && event.end_date !== event.start_date && ` – ${eventDate(event.end_date, { dateStyle: "long" })}`}
          {event.start_time && `, ${event.start_time.slice(0, 5)}`}
          {event.end_time && ` – ${event.end_time.slice(0, 5)}`}
          {(event.start_time || event.end_time) && ` (${eventTimeZone(event)})`}</p>
        <p><strong>Location:</strong> {eventLocation(event, locations)}
          {event.street_address && ` · ${event.street_address}`}{event.zip_code && ` ${event.zip_code}`}</p>
        {event.description && <p className="event-description">{event.description}</p>}
        {eventSoldOut(event) ? <p className="sold-out">Sold Out</p> : ticket &&
          <p><a className="event-ticket" href={ticket} target="_blank" rel="noopener noreferrer">Get tickets ↗</a></p>}
      </article>
    </DirectoryFrame>
  );
}

export default function EventPage(props: {
  params: Promise<{ id: string }>;
  searchParams: Promise<SearchParams>;
}) {
  return <Suspense fallback={<main className="page-wrap">Loading event…</main>}><EventContent {...props} /></Suspense>;
}
