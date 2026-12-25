import { io } from "next/cache";
import Link from "next/link";
import { CustomerSupportModeBanner } from "@/components/admin-customer-support-controls";
import { CustomerEventForm } from "@/components/customer-event-form";
import { requireCustomerSupportContext } from "@/lib/admin-customer-support";
import { eventDate, eventIsUpcoming } from "@/lib/events";
import { getLocations } from "@/lib/supabase/public-data";
import { saveSupportEvent } from "@/app/admin/customers/manage/actions";

export const instant = false;

const timeZones = Array.from(new Set(["America/New_York", "UTC", ...Intl.supportedValuesOf("timeZone")]));

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
}

export default async function CustomerSupportEventsPage() {
  await io();
  const { supabase, session } = await requireCustomerSupportContext();
  const [events, locations] = await Promise.all([
    supabase.from("events").select("*").eq("owner_id", session.customer_user_id)
      .order("start_date", { ascending: false }).limit(100),
    getLocations(),
  ]);
  if (events.error) throw new Error("Unable to load the selected customer's events.", { cause: events.error });
  const eventRows = dataOrThrow(events, "Unable to load the selected customer's events.");

  return (
    <main className="page-wrap application-page admin-customer-support-page">
      <CustomerSupportModeBanner session={session} />
      <div className="review-header">
        <h1>My Events</h1>
        <Link href="/admin/customers/manage">Back to customer dashboard</Link>
      </div>
      <p>Changes are made under your administrator identity and logged with the support reason. Suspended events cannot be edited or reinstated here.</p>
      <datalist id="customer-event-time-zones">
        {timeZones.map((timeZone) => <option key={timeZone} value={timeZone} />)}
      </datalist>
      {session.can_manage && (
        <section className="application-card">
          <h2>Create an event</h2>
          <CustomerEventForm locations={locations} actionOverride={saveSupportEvent} />
        </section>
      )}
      {eventRows.map((event) => {
        const suspended = event.content_status === "suspended";
        const status = suspended ? "Suspended by administrator"
          : event.content_status === "published" && !eventIsUpcoming(event) ? "Expired"
            : event.content_status === "published" ? "Published" : "Unpublished";
        return (
          <section className="application-card customer-event-card" key={event.id}>
            <div className="review-header">
              <h2>{event.title}</h2>
              {event.content_status === "published" && eventIsUpcoming(event) &&
                <a href={`/events/${event.id}`}>View event</a>}
            </div>
            <p>Status: {status} · {eventDate(event.start_date, { dateStyle: "long" })}
              {event.sold_out && " · Sold Out"}</p>
            {session.can_manage && !suspended ? (
              <CustomerEventForm event={event} locations={locations} actionOverride={saveSupportEvent} />
            ) : <p>{suspended ? "Administrator suspension prevents support-mode changes." : "This account is read-only."}</p>}
          </section>
        );
      })}
      {!eventRows.length && <p>No events found.</p>}
    </main>
  );
}
