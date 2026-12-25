import { LocationLink } from "@/components/location-link";
import { eventDate, eventLocation, eventSoldOut } from "@/lib/events";
import { eventImageUrl } from "@/lib/event-image-url";
import type { Locations, PublicEvent } from "@/lib/supabase/public-data";

export function EventCards({ events, locations, previewEmpty = false }: {
  events: PublicEvent[]; locations: Locations; previewEmpty?: boolean;
}) {
  if (!events.length && previewEmpty) return (
    <div className="events-grid">
      {[1, 2, 3].map((number) => (
        <div className="event-card event-placeholder" key={number}>
          <strong>Event position {number}</strong><small>Development preview · No event available</small>
        </div>
      ))}
    </div>
  );
  if (!events.length) return (
    <div className="empty-events"><span aria-hidden="true">✦</span><div><strong>More to come.</strong>
      <p>There are no upcoming events for this location yet. Check back soon.</p></div></div>
  );
  return (
    <div className="events-grid">
      {events.map((event) => {
        const image = eventImageUrl(event.image_url);
        return (
          <LocationLink className="event-card" href={`/events/${event.id}`} key={event.id}>
            {image && (
              // eslint-disable-next-line @next/next/no-img-element
              <img src={image} alt="" referrerPolicy="no-referrer" />
            )}
            <time dateTime={event.start_date} className="event-date">
              <span>{eventDate(event.start_date, { month: "short" })}</span>
              <strong>{eventDate(event.start_date, { day: "numeric" })}</strong>
            </time>
            <span><strong>{event.title}</strong><small>{eventLocation(event, locations)}</small>
              {eventSoldOut(event) && <small className="sold-out">Sold Out</small>}</span>
            <span className="event-arrow" aria-hidden="true">↗</span>
          </LocationLink>
        );
      })}
    </div>
  );
}
