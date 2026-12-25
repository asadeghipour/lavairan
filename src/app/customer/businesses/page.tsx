import { Suspense } from "react";
import { io } from "next/cache";
import { redirect } from "next/navigation";
import { CustomerBusinessForm } from "@/components/customer-business-form";
import { HeritageBanner } from "@/components/heritage-banner";
import { getCategories, getLocations } from "@/lib/supabase/public-data";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";

async function BusinessesContent() {
  await io();
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) redirect("/customer/login");
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) throw new Error("Unable to verify customer access.", { cause: readyError });
  if (!ready) redirect("/customer/login");

  const [businesses, categories, locations] = await Promise.all([
    supabase.from("businesses").select(
      "id, name, description, website_url, phone, email, street_address, city_id, state_id, zip_code, logo_url, content_status",
    ).eq("owner_id", user.user.id).order("created_at", { ascending: false }),
    getCategories(),
    getLocations(),
  ]);
  if (businesses.error) throw new Error("Unable to load your businesses.", { cause: businesses.error });

  const businessIds = businesses.data.map((business) => business.id);
  const [businessCategories, listings] = businessIds.length ? await Promise.all([
    supabase.from("business_categories").select("business_id, category_id").in("business_id", businessIds),
    supabase.from("business_listings").select("business_id, tier, content_status").in("business_id", businessIds),
  ]) : [{ data: [], error: null }, { data: [], error: null }];
  if (businessCategories.error) throw new Error("Unable to load business categories.", { cause: businessCategories.error });
  if (listings.error) throw new Error("Unable to load listing status.", { cause: listings.error });

  return (
    <main className="page-wrap application-page customer-businesses-page">
      <HeritageBanner compact />
      <div className="review-header">
        <h1>My Businesses</h1>
        <a href="/customer">Back to dashboard</a>
      </div>
      <p>Create and manage your business directory listings. Basic listings are free; premium entitlements are preserved.</p>
      <section className="application-card">
        <h2>Add a business</h2>
        <CustomerBusinessForm categories={categories} locations={locations} categoryIds={[]}
          listingTier={null} listingStatus="draft" />
      </section>
      {businesses.data.map((business) => {
        const categoryIds = businessCategories.data
          .filter((item) => item.business_id === business.id)
          .map((item) => item.category_id);
        const listing = listings.data.find((item) => item.business_id === business.id);
        const listingStatus = listing?.content_status === "suspended" || business.content_status === "suspended"
          ? "suspended" : listing?.content_status === "published" && business.content_status === "published"
            ? "published" : "draft";
        return (
          <section className="application-card customer-business-card" key={business.id}>
            <h2>{business.name}</h2>
            <p>Status: {listingStatus === "published" ? "Published" : listingStatus === "suspended" ? "Suspended" : "Unpublished"}
              {listing && ` · ${listing.tier === "premium" ? "Premium" : "Free"}`}</p>
            <CustomerBusinessForm business={business} categoryIds={categoryIds}
              listingTier={listing?.tier ?? null} listingStatus={listingStatus}
              categories={categories} locations={locations} />
          </section>
        );
      })}
      {!businesses.data.length && <p>No businesses yet. Create one above to get started.</p>}
    </main>
  );
}

export default function CustomerBusinessesPage() {
  return <Suspense fallback={<main className="page-wrap">Loading businesses…</main>}><BusinessesContent /></Suspense>;
}
