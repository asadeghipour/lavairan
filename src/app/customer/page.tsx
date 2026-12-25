import { Suspense } from "react";
import { io } from "next/cache";
import { redirect } from "next/navigation";
import { HeritageBanner } from "@/components/heritage-banner";
import { CustomerMfa } from "@/components/customer-mfa";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";

async function signOut() {
  "use server";
  const supabase = await createClient();
  const { error } = await supabase.auth.signOut();
  if (error) throw new Error("Unable to sign out.", { cause: error });
  redirect("/customer/login");
}

async function CustomerContent() {
  await io();
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) redirect("/customer/login");
  const [ready, profile] = await Promise.all([
    supabase.rpc("customer_session_ready"),
    supabase.from("profiles").select("full_name, role, account_status, deletion_state")
      .eq("id", user.user.id).maybeSingle(),
  ]);
  if (ready.error) throw new Error("Unable to verify customer security policy.", { cause: ready.error });
  if (profile.error) throw new Error("Unable to verify customer account.", { cause: profile.error });
  if (!ready.data || profile.data?.role !== "customer" || profile.data.account_status !== "active" ||
      profile.data.deletion_state === "completed") redirect("/customer/login");

  const id = user.user.id;
  const [businesses, ads, events, adPurchases, listingPurchases, subscriptions, paymentHistory] = await Promise.all([
    supabase.from("businesses").select("id, name, content_status").eq("owner_id", id).order("created_at", { ascending: false }).limit(50),
    supabase.from("advertisements").select("id, title, content_status").eq("owner_id", id).order("created_at", { ascending: false }).limit(50),
    supabase.from("events").select("id, title, content_status, start_date").eq("owner_id", id).order("created_at", { ascending: false }).limit(50),
    supabase.from("ad_purchases").select("id, payment_verified, is_active, starts_at, expires_at").eq("owner_id", id).order("created_at", { ascending: false }).limit(50),
    supabase.from("listing_purchases").select("id, payment_verified, is_active, starts_at, expires_at").eq("owner_id", id).order("created_at", { ascending: false }).limit(50),
    supabase.from("ad_subscriptions").select("id, state, cadence, auto_renew, paid_through").eq("owner_id", id).order("created_at", { ascending: false }).limit(50),
    supabase.rpc("get_customer_payment_history"),
  ]);
  for (const result of [businesses, ads, events, adPurchases, listingPurchases, subscriptions, paymentHistory]) {
    if (result.error) throw new Error("Unable to load customer records.", { cause: result.error });
  }
  const factors = user.user.factors?.filter((factor) => factor.status === "verified") ?? [];

  return (
    <main className="page-wrap application-page">
      <HeritageBanner compact />
      <div className="review-header">
        <h1>Customer dashboard</h1>
        <form action={signOut}><button>Sign out</button></form>
      </div>
      <p>Showing up to 50 of your most recent records in each list.</p>
      <section className="application-card">
        <div className="section-heading">
          <h2>My Businesses</h2>
          <a className="text-link" href="/customer/businesses">Manage businesses →</a>
        </div>
        {businesses.data?.length ? <ul>{businesses.data.map((item) => <li key={item.id}>{item.name} — {item.content_status}</li>)}</ul> : <p>No businesses found.</p>}
      </section>
      <section className="application-card">
        <div className="section-heading">
          <h2>My Advertisements</h2>
          <a className="text-link" href="/customer/advertisements">Manage advertisements →</a>
        </div>
        {ads.data?.length ? <ul>{ads.data.map((item) => <li key={item.id}>{item.title} — {item.content_status}</li>)}</ul> : <p>No advertisements found.</p>}
      </section>
      <section className="application-card">
        <div className="section-heading">
          <h2>My Events</h2>
          <a className="text-link" href="/customer/events">Manage events →</a>
        </div>
        {events.data?.length ? <ul>{events.data.map((item) => <li key={item.id}>{item.title} — {item.content_status} ({item.start_date})</li>)}</ul> : <p>No events found.</p>}
      </section>
      <section className="application-card">
        <h2>Billing and Subscriptions</h2>
        <h3>Advertisement purchases</h3>
        {adPurchases.data?.length ? <ul>{adPurchases.data.map((item) => <li key={item.id}>{item.id} — payment {item.payment_verified ? "verified" : "not verified"}, {item.is_active ? "active" : "inactive"}</li>)}</ul> : <p>No advertisement purchases found.</p>}
        <h3>Listing purchases</h3>
        {listingPurchases.data?.length ? <ul>{listingPurchases.data.map((item) => <li key={item.id}>{item.id} — payment {item.payment_verified ? "verified" : "not verified"}, {item.is_active ? "active" : "inactive"}</li>)}</ul> : <p>No listing purchases found.</p>}
        <h3>Advertisement subscriptions</h3>
        {subscriptions.data?.length ? <ul>{subscriptions.data.map((item) => <li key={item.id}>{item.id} — {item.state}, {item.cadence}, auto-renew {item.auto_renew ? "on" : "off"}{item.paid_through ? `, paid through ${item.paid_through}` : ""}</li>)}</ul> : <p>No subscriptions found.</p>}
        <h3>Payment history</h3>
        {paymentHistory.data?.length ? (
          <ul>
            {paymentHistory.data.map((item) => (
              <li key={item.attempt_id}>
                {item.advertisement_title} — {new Intl.NumberFormat("en-US", {
                  style: "currency",
                  currency: item.currency,
                }).format(item.amount_cents / 100)} ({item.billing_period ?? "one-time"})
                {" — "}{item.status.replaceAll("_", " ")}
                {item.card_brand && item.card_last_four
                  ? ` — ${item.card_brand} ending in ${item.card_last_four}`
                  : ""}
                {item.transaction_id ? ` — transaction ${item.transaction_id}` : ""}
              </li>
            ))}
          </ul>
        ) : <p>No advertising payments found.</p>}
      </section>
      <section className="application-card">
        <h2>Profile and Security</h2>
        <p>{profile.data.full_name}</p>
        <p>{user.user.email}</p>
        <p>Account status: {profile.data.account_status}</p>
        <p>Multi-factor authentication: {factors.length ? "enabled" : "not enabled"}</p>
        <CustomerMfa factors={factors} />
      </section>
    </main>
  );
}

export default function CustomerPage() {
  return <Suspense fallback={<main className="page-wrap">Loading dashboard…</main>}><CustomerContent /></Suspense>;
}
