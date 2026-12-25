import { io } from "next/cache";
import Link from "next/link";
import { CustomerSupportModeBanner } from "@/components/admin-customer-support-controls";
import { requireCustomerSupportContext } from "@/lib/admin-customer-support";

export const instant = false;

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
}

export default async function CustomerSupportDashboardPage() {
  await io();
  const { supabase, session } = await requireCustomerSupportContext();
  const customerId = session.customer_user_id;
  const [businesses, events, advertisements] = await Promise.all([
    supabase.from("businesses").select("id, name, content_status")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(50),
    supabase.from("events").select("id, title, content_status, start_date")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(50),
    supabase.from("advertisements").select("id, title, content_status")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(50),
  ]);
  for (const result of [businesses, events, advertisements]) {
    if (result.error) throw new Error("Unable to load the selected customer's dashboard.", { cause: result.error });
  }
  const businessRows = dataOrThrow(businesses, "Unable to load customer businesses.");
  const eventRows = dataOrThrow(events, "Unable to load customer events.");
  const adRows = dataOrThrow(advertisements, "Unable to load customer advertisements.");
  return (
    <main className="page-wrap application-page admin-customer-support-page">
      <CustomerSupportModeBanner session={session} />
      <div className="review-header">
        <h1>Customer dashboard</h1>
      </div>
      <p>Support mode uses your administrator session. Customer passwords, payment credentials, agreements, and billing controls are not available here.</p>
      {!session.can_manage && <p className="customer-ad-unavailable">This account is not eligible for changes. The dashboard is read-only.</p>}
      <section className="application-card">
        <div className="section-heading">
          <h2>My Businesses</h2>
          {session.can_manage && <Link className="text-link" href="/admin/customers/manage/businesses">Manage businesses →</Link>}
        </div>
        {businessRows.length ? <ul>{businessRows.map((item) =>
          <li key={item.id}>{item.name} — {item.content_status}</li>)}</ul> : <p>No businesses found.</p>}
      </section>
      <section className="application-card">
        <div className="section-heading">
          <h2>My Advertisements</h2>
          {session.can_manage && <Link className="text-link" href="/admin/customers/manage/advertisements">Manage drafts →</Link>}
        </div>
        {adRows.length ? <ul>{adRows.map((item) =>
          <li key={item.id}>{item.title} — {item.content_status}</li>)}</ul> : <p>No advertisements found.</p>}
      </section>
      <section className="application-card">
        <div className="section-heading">
          <h2>My Events</h2>
          {session.can_manage && <Link className="text-link" href="/admin/customers/manage/events">Manage events →</Link>}
        </div>
        {eventRows.length ? <ul>{eventRows.map((item) =>
          <li key={item.id}>{item.title} — {item.content_status} ({item.start_date})</li>)}</ul> : <p>No events found.</p>}
      </section>
    </main>
  );
}
