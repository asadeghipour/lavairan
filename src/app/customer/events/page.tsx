import { Suspense } from "react";
import { io } from "next/cache";
import { redirect } from "next/navigation";
import { CustomerEventForm } from "@/components/customer-event-form";
import { HeritageBanner } from "@/components/heritage-banner";
import { eventIsUpcoming, eventDate } from "@/lib/events";
import { getLocations } from "@/lib/supabase/public-data";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";

const timeZones = Array.from(new Set(["America/New_York", "UTC", ...Intl.supportedValuesOf("timeZone")]));

async function EventsContent() {
  await io();
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) redirect("/customer/login");
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) throw new Error("Unable to verify customer access.", { cause: readyError });
  if (!ready) redirect("/customer/login");

  const [events, locations] = await Promise.all([
    supabase.from("events").select("*").eq("owner_id", user.user.id)
      .order("start_date", { ascending: false }).limit(50),
    getLocations(),
  ]);
  if (events.error) throw new Error("Unable to load your events.", { cause: events.error });

  return (
    <main className="page-wrap application-page customer-events-page">
      <HeritageBanner compact />
      <div className="review-header">
        <h1>My Events</h1>
        <a href="/customer">Back to dashboard</a>
      </div>
      <p>Create and manage your events. Active customers can publish or unpublish without an additional approval step.</p>
      <datalist id="customer-event-time-zones">
        {timeZones.map((timeZone) => <option key={timeZone} value={timeZone} />)}
      </datalist>
      <section className="application-card">
        <h2>Create an event</h2>
        <CustomerEventForm locations={locations} />
      </section>
      {events.data.map((event) => {
        const status = event.content_status === "suspended" ? "Suspended by administrator"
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
            <CustomerEventForm event={event} locations={locations} />
          </section>
        );
      })}
      {!events.data.length && <p>No events yet. Create one above to get started.</p>}
      {events.data.length === 50 && <p>Showing your 50 most recent events.</p>}
    </main>
  );
}

export default function CustomerEventsPage() {
  return <Suspense fallback={<main className="page-wrap">Loading events…</main>}><EventsContent /></Suspense>;
}
