import { io } from "next/cache";
import Link from "next/link";
import { CustomerSupportModeBanner } from "@/components/admin-customer-support-controls";
import { CustomerAdvertisementForm } from "@/components/customer-advertisement-form";
import { saveSupportAdDraft } from "@/app/admin/customers/manage/actions";
import { requireCustomerSupportContext } from "@/lib/admin-customer-support";
import { buildCustomerAdOptions } from "@/lib/customer-advertising";
import { getCategories, getLocations } from "@/lib/supabase/public-data";

export const instant = false;

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
}

export default async function CustomerSupportAdvertisementsPage() {
  await io();
  const { supabase, session } = await requireCustomerSupportContext();
  const now = new Date();
  const [
    advertisements, purchases, reservations, positions, dimensions, plans,
    prices, productTypes, requirements, locations, categories,
  ] = await Promise.all([
    supabase.from("advertisements").select("*").eq("owner_id", session.customer_user_id)
      .order("created_at", { ascending: false }).limit(100),
    supabase.from("ad_purchases").select("ad_id").eq("owner_id", session.customer_user_id).limit(500),
    supabase.from("ad_reservations").select("ad_id, status").eq("owner_id", session.customer_user_id).limit(500),
    supabase.from("ad_positions")
      .select("id, page, position_type, position_number, coverage, strategy, ad_size, enabled"),
    supabase.from("ad_pricing_dimensions")
      .select("plan_id, page, position_type, ad_size, coverage, strategy, duration_days"),
    supabase.from("pricing_plans")
      .select("id, name, product_type_id, billing_model, billing_period, is_purchasable"),
    supabase.from("pricing").select("id, plan_id, price_cents, valid_from, valid_until, created_at"),
    supabase.from("product_types").select("id, name"),
    supabase.from("ad_size_requirements").select("ad_size, width_px, height_px"),
    getLocations(),
    getCategories(),
  ]);
  for (const result of [
    advertisements, purchases, reservations, positions, dimensions, plans,
    prices, productTypes, requirements,
  ]) {
    if (result.error) throw new Error("Unable to load customer advertisement draft data.", { cause: result.error });
  }
  const adRows = dataOrThrow(advertisements, "Unable to load customer advertisement drafts.");
  const purchaseRows = dataOrThrow(purchases, "Unable to load customer advertisement purchases.");
  const reservationRows = dataOrThrow(reservations, "Unable to load customer advertisement reservations.");
  const positionRows = dataOrThrow(positions, "Unable to load advertisement positions.");
  const dimensionRows = dataOrThrow(dimensions, "Unable to load advertisement pricing dimensions.");
  const planRows = dataOrThrow(plans, "Unable to load advertisement pricing plans.");
  const priceRows = dataOrThrow(prices, "Unable to load advertisement price versions.");
  const productTypeRows = dataOrThrow(productTypes, "Unable to load advertisement product types.");
  const imageRequirements = dataOrThrow(requirements, "Unable to load advertisement image dimensions.");
  const currentPricePlanIds = new Set(priceRows.filter((price) =>
    new Date(price.valid_from).getTime() <= now.getTime() &&
    (price.valid_until === null || new Date(price.valid_until).getTime() > now.getTime()))
    .map((price) => price.plan_id));
  const productNames = new Map(productTypeRows.map((item) => [item.id, item.name]));
  const plansWithCurrentPrices = planRows.filter((plan) =>
    plan.is_purchasable && currentPricePlanIds.has(plan.id) &&
    productNames.get(plan.product_type_id) === "Advertisement");
  const options = buildCustomerAdOptions(
    positionRows,
    dimensionRows,
    plansWithCurrentPrices,
    priceRows,
    productTypeRows,
    {},
    now,
  );
  const adIdsWithPurchases = new Set(purchaseRows.map((item) => item.ad_id));
  const adIdsWithReservations = new Set(reservationRows.map((item) => item.ad_id));

  return (
    <main className="page-wrap application-page admin-customer-support-page">
      <CustomerSupportModeBanner session={session} />
      <div className="review-header">
        <h1>My Advertisements</h1>
        <Link href="/admin/customers/manage">Back to customer dashboard</Link>
      </div>
      <p>Support mode creates or edits drafts only. It never publishes an ad, reserves inventory, accepts consent, or processes payment.</p>
      {session.can_manage && (
        <section className="application-card">
          <h2>Create an advertisement draft</h2>
          {options.length ? (
            <CustomerAdvertisementForm options={options} regions={locations.regions}
              states={locations.states} categories={categories} imageRequirements={imageRequirements}
              paymentConfigured={false} displayCurrency={null} supportMode supportAction={saveSupportAdDraft} />
          ) : <p className="customer-ad-unavailable">
            No currently configured placement is available for a new draft. Existing drafts may still receive creative-only edits.
          </p>}
        </section>
      )}
      {adRows.map((ad) => {
        const hasPurchase = adIdsWithPurchases.has(ad.id);
        const hasReservation = adIdsWithReservations.has(ad.id);
        const editable = session.can_manage && ad.content_status === "draft" && !hasPurchase && !hasReservation;
        const status = ad.content_status === "suspended" ? "Suspended by administrator"
          : hasPurchase ? "Has purchase history — support edits disabled"
            : hasReservation ? "Has reservation history — support edits disabled"
              : ad.content_status === "draft" ? "Unpublished draft" : ad.content_status;
        return (
          <section className="application-card customer-ad-card" key={ad.id}>
            <h2>{ad.title}</h2>
            <p>Status: {status}</p>
            {editable ? (
              <CustomerAdvertisementForm ad={ad} options={options} regions={locations.regions}
                states={locations.states} categories={categories} imageRequirements={imageRequirements}
                paymentConfigured={false} displayCurrency={null} supportMode supportAction={saveSupportAdDraft} />
            ) : <p>This advertisement cannot be changed through support mode.</p>}
          </section>
        );
      })}
      {!adRows.length && <p>No advertisements found.</p>}
    </main>
  );
}
