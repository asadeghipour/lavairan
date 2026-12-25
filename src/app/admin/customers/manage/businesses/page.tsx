import { io } from "next/cache";
import Link from "next/link";
import { CustomerBusinessForm } from "@/components/customer-business-form";
import { CustomerSupportModeBanner } from "@/components/admin-customer-support-controls";
import { requireCustomerSupportContext } from "@/lib/admin-customer-support";
import { getCategories, getLocations } from "@/lib/supabase/public-data";
import { saveSupportBusiness } from "@/app/admin/customers/manage/actions";

export const instant = false;

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
}

export default async function CustomerSupportBusinessesPage() {
  await io();
  const { supabase, session } = await requireCustomerSupportContext();
  const customerId = session.customer_user_id;
  const [businesses, categories, locations] = await Promise.all([
    supabase.from("businesses").select(
      "id, name, description, website_url, phone, email, street_address, city_id, state_id, zip_code, logo_url, content_status",
    ).eq("owner_id", customerId).order("created_at", { ascending: false }),
    getCategories(),
    getLocations(),
  ]);
  if (businesses.error) throw new Error("Unable to load the selected customer's businesses.", { cause: businesses.error });

  const businessIds = businesses.data.map((business) => business.id);
  const [businessCategories, listings] = businessIds.length ? await Promise.all([
    supabase.from("business_categories").select("business_id, category_id").in("business_id", businessIds),
    supabase.from("business_listings").select("business_id, tier, content_status").in("business_id", businessIds),
  ]) : [{ data: [], error: null }, { data: [], error: null }];
  if (businessCategories.error) throw new Error("Unable to load customer business categories.", { cause: businessCategories.error });
  if (listings.error) throw new Error("Unable to load customer listing entitlements.", { cause: listings.error });
  const businessRows = dataOrThrow(businesses, "Unable to load customer businesses.");
  const categoryRows = dataOrThrow(businessCategories, "Unable to load customer business categories.");
  const listingRows = dataOrThrow(listings, "Unable to load customer listing entitlements.");

  return (
    <main className="page-wrap application-page admin-customer-support-page">
      <CustomerSupportModeBanner session={session} />
      <div className="review-header">
        <h1>My Businesses</h1>
        <Link href="/admin/customers/manage">Back to customer dashboard</Link>
      </div>
      <p>Changes are made under your administrator identity and logged with the support reason. Premium listing entitlements remain unchanged.</p>
      {session.can_manage && (
        <section className="application-card">
          <h2>Add a business</h2>
          <CustomerBusinessForm categories={categories} locations={locations} categoryIds={[]}
            listingTier={null} listingStatus="draft" actionOverride={saveSupportBusiness} />
        </section>
      )}
      {businessRows.map((business) => {
        const categoryIds = categoryRows
          .filter((item) => item.business_id === business.id)
          .map((item) => item.category_id);
        const listing = listingRows.find((item) => item.business_id === business.id);
        const suspended = business.content_status === "suspended" || listing?.content_status === "suspended";
        const listingStatus = suspended ? "suspended"
          : business.content_status === "published" && listing?.content_status === "published"
            ? "published" : "draft";
        return (
          <section className="application-card customer-business-card" key={business.id}>
            <h2>{business.name}</h2>
            <p>Status: {listingStatus === "published" ? "Published" : suspended ? "Suspended by administrator" : "Unpublished"}
              {listing && ` · ${listing.tier === "premium" ? "Premium" : "Free"}`}</p>
            {session.can_manage && !suspended ? (
              <CustomerBusinessForm business={business} categoryIds={categoryIds}
                listingTier={listing?.tier ?? null} listingStatus={listingStatus}
                categories={categories} locations={locations} actionOverride={saveSupportBusiness} />
            ) : <p>{suspended ? "Administrator suspension prevents support-mode changes." : "This account is read-only."}</p>}
          </section>
        );
      })}
      {!businessRows.length && <p>No businesses found.</p>}
    </main>
  );
}
