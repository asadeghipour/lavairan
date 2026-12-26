import { Suspense } from "react";
import { io } from "next/cache";
import { redirect } from "next/navigation";
import { CustomerAdvertisementForm } from "@/components/customer-advertisement-form";
import { HeritageBanner } from "@/components/heritage-banner";
import { buildCustomerAdOptions } from "@/lib/customer-advertising";
import { getCategories, getLocations } from "@/lib/supabase/public-data";
import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";
import { getConfiguredCurrency, getPaymentConfiguration } from "@/lib/payments/configuration";

function queryData<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) {
    throw new Error(message, { cause: result.error });
  }
  return result.data;
}

async function AdvertisementsContent() {
  await io();
  const supabase = await createClient<CustomerDatabase>();
  const { data: user, error: userError } = await supabase.auth.getUser();
  if (userError || !user.user) redirect("/customer/login");
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) throw new Error("Unable to verify customer access.", { cause: readyError });
  if (!ready) redirect("/customer/login");

  const [
    advertisements, purchases, reservations, subscriptions, complimentaryGrants, positions, dimensions, plans, prices,
    productTypes, imageRequirementsResult, locations, categories,
  ] =
    await Promise.all([
      supabase.from("advertisements").select("*").eq("owner_id", user.user.id)
        .order("created_at", { ascending: false }).limit(100),
      supabase.from("ad_purchases")
        .select("id, ad_id, inventory_managed, payment_verified, is_active, starts_at, expires_at, created_at")
        .eq("owner_id", user.user.id).order("created_at", { ascending: false }).limit(500),
      supabase.from("ad_reservations")
        .select("id, purchase_id, ad_id, plan_id, page, position_type, strategy, ad_size, coverage, status, hold_expires_at, starts_at, expires_at, created_at")
        .eq("owner_id", user.user.id).order("created_at", { ascending: false }).limit(500),
      supabase.from("ad_subscriptions")
        .select("id, ad_id, state, cadence, auto_renew, paid_through")
        .eq("owner_id", user.user.id).order("created_at", { ascending: false }).limit(100),
      supabase.from("complimentary_ad_grants")
        .select("id, ad_id, position_id, page, position_type, strategy, ad_size, coverage, starts_at, expires_at, status")
        .eq("owner_id", user.user.id).eq("status", "active")
        .lte("starts_at", new Date().toISOString()).gt("expires_at", new Date().toISOString())
        .order("created_at", { ascending: false }).limit(100),
      supabase.from("ad_positions")
        .select("id, page, position_type, position_number, coverage, strategy, ad_size, enabled"),
      supabase.from("ad_pricing_dimensions")
        .select("plan_id, page, position_type, ad_size, coverage, strategy, duration_days"),
      supabase.from("pricing_plans")
        .select("id, name, product_type_id, billing_model, billing_period, is_purchasable"),
      supabase.from("pricing")
        .select("id, plan_id, price_cents, valid_from, valid_until, created_at"),
      supabase.from("product_types").select("id, name"),
      supabase.from("ad_size_requirements").select("ad_size, width_px, height_px"),
      getLocations(),
      getCategories(),
    ]);

  const adRows = queryData(advertisements, "Unable to load your advertisements.");
  const purchaseRows = queryData(purchases, "Unable to load your advertisement purchases.");
  const reservationRows = queryData(reservations, "Unable to load your advertisement reservations.");
  const subscriptionRows = queryData(subscriptions, "Unable to load your advertisement subscriptions.");
  const complimentaryGrantRows = queryData(complimentaryGrants, "Unable to load complimentary advertisement placements.");
  const positionRows = queryData(positions, "Unable to load enabled advertisement positions.");
  const dimensionRows = queryData(dimensions, "Unable to load advertisement pricing dimensions.");
  const planRows = queryData(plans, "Unable to load advertisement pricing plans.");
  const priceRows = queryData(prices, "Unable to load current advertisement prices.");
  const productTypeRows = queryData(productTypes, "Unable to load advertisement product types.");
  const imageRequirements = queryData(imageRequirementsResult, "Unable to load advertisement image dimensions.");

  const now = new Date();
  const productNames = new Map(productTypeRows.map((item) => [item.id, item.name]));
  const currentPricePlanIds = new Set(priceRows.filter((price) =>
    new Date(price.valid_from).getTime() <= now.getTime() &&
    (price.valid_until === null || new Date(price.valid_until).getTime() > now.getTime()))
    .map((price) => price.plan_id));
  const annualPlanIds = [...new Set(planRows.filter((plan) =>
    plan.is_purchasable && plan.billing_model === "calendar_month" &&
    productNames.get(plan.product_type_id) === "Advertisement" && currentPricePlanIds.has(plan.id))
    .map((plan) => plan.id))];
  const annualPriceEntries = await Promise.all(annualPlanIds.map(async (planId) => {
    const result = await supabase.rpc("get_customer_ad_annual_price", { p_plan_id: planId });
    if (result.error) throw new Error("Unable to load configured annual advertisement pricing.", { cause: result.error });
    return [planId, result.data] as const;
  }));
  const annualPrices = Object.fromEntries(annualPriceEntries);
  const paymentConfiguration = getPaymentConfiguration();
  const paymentConfigured = paymentConfiguration !== null;
  const displayCurrency = paymentConfiguration?.currency ?? getConfiguredCurrency();
  const options = buildCustomerAdOptions(
    positionRows,
    dimensionRows,
    planRows,
    priceRows,
    productTypeRows,
    annualPrices,
    now,
  );

  const purchasesByAd = new Map<string, typeof purchaseRows>();
  for (const purchase of purchaseRows) {
    const items = purchasesByAd.get(purchase.ad_id) ?? [];
    items.push(purchase);
    purchasesByAd.set(purchase.ad_id, items);
  }
  const reservationsByAd = new Map<string, typeof reservationRows>();
  for (const reservation of reservationRows) {
    const items = reservationsByAd.get(reservation.ad_id) ?? [];
    items.push(reservation);
    reservationsByAd.set(reservation.ad_id, items);
  }
  const reservationByAd = new Map<string, (typeof reservationRows)[number]>();
  for (const [adId, items] of reservationsByAd) {
    reservationByAd.set(adId, items.find((item) =>
      item.status === "held" && new Date(item.hold_expires_at).getTime() > now.getTime()) ?? items[0]);
  }
  const grantsByAd = new Map<string, typeof complimentaryGrantRows>();
  for (const grant of complimentaryGrantRows) {
    const items = grantsByAd.get(grant.ad_id) ?? [];
    items.push(grant);
    grantsByAd.set(grant.ad_id, items);
  }
  const subscriptionsByAd = new Map<string, typeof subscriptionRows>();
  for (const subscription of subscriptionRows) {
    const items = subscriptionsByAd.get(subscription.ad_id) ?? [];
    items.push(subscription);
    subscriptionsByAd.set(subscription.ad_id, items);
  }

  function hasCurrentPaidPlacement(adId: string) {
    return (purchasesByAd.get(adId) ?? []).some((purchase) => {
      if (!purchase.payment_verified || !purchase.is_active ||
          !purchase.starts_at || !purchase.expires_at ||
          new Date(purchase.starts_at).getTime() > now.getTime() ||
          new Date(purchase.expires_at).getTime() <= now.getTime()) return false;
      if (!purchase.inventory_managed) return true;
      return (reservationsByAd.get(adId) ?? []).some((reservation) =>
        reservation.purchase_id === purchase.id && reservation.status === "confirmed" &&
        new Date(reservation.starts_at).getTime() <= now.getTime() &&
        new Date(reservation.expires_at).getTime() > now.getTime());
    });
  }

  return (
    <main className="page-wrap application-page customer-advertisements-page">
      <HeritageBanner compact />
      <div className="review-header">
        <h1>My Advertisements</h1>
        <a href="/customer">Back to dashboard</a>
      </div>
      <p>Manage your ad creatives and configured placements. Pausing an eligible ad does not cancel its paid reservation.</p>

      <section className="application-card">
        <h2>Create an advertisement</h2>
        {options.length ? (
          <CustomerAdvertisementForm options={options} regions={locations.regions} states={locations.states}
            categories={categories} imageRequirements={imageRequirements}
            paymentConfigured={paymentConfigured} displayCurrency={displayCurrency} />
        ) : (
          <div className="customer-ad-unavailable" role="status">
            <strong>New placements are not available yet.</strong>
            <p>No enabled advertising positions with current configured prices are available. No sizes or prices are estimated. An administrator must configure inventory and pricing before a new ad can be reserved.</p>
          </div>
        )}
      </section>

      {adRows.map((ad) => {
        const adPurchases = purchasesByAd.get(ad.id) ?? [];
        const currentPaid = hasCurrentPaidPlacement(ad.id);
        const activeGrant = (grantsByAd.get(ad.id) ?? []).find((grant) =>
          grant.status === "active" && new Date(grant.starts_at).getTime() <= now.getTime() &&
          new Date(grant.expires_at).getTime() > now.getTime()) ?? null;
        const currentEntitlement = currentPaid || activeGrant !== null;
        const hasCurrentHold = (reservationsByAd.get(ad.id) ?? []).some((item) =>
          item.status === "held" && new Date(item.hold_expires_at).getTime() > now.getTime());
        const status = ad.content_status === "suspended"
          ? "Suspended by administrator"
          : currentEntitlement && ad.content_status === "draft"
            ? "Paused — paid or complimentary placement retained"
            : currentPaid
              ? "Published with active verified payment"
              : activeGrant
                ? "Published with active complimentary placement"
              : hasCurrentHold
                ? "Unpaid temporary hold — not published"
                : ad.content_status === "published"
                  ? "Not currently eligible for public display"
                  : "Draft — no active verified payment";
        const canPause = currentEntitlement && ad.content_status === "published";
        const canResume = currentEntitlement && ad.content_status === "draft";
        const lastReservation = reservationByAd.get(ad.id) ?? null;
        const paidCount = adPurchases.filter((purchase) => purchase.payment_verified).length;
        return (
          <section className="application-card customer-ad-card" key={ad.id}>
            <div className="review-header">
              <h2>{ad.title}</h2>
              {ad.content_status === "published" && currentEntitlement &&
                <span className="customer-ad-status-live">Published</span>}
            </div>
            <p>Status: {status}</p>
            <p>Verified advertisement purchases: {paidCount}</p>
            {ad.content_status === "suspended" &&
              <p className="customer-ad-suspended-note">Only an administrator can reinstate a suspended advertisement.</p>}
            <CustomerAdvertisementForm ad={ad} options={options} regions={locations.regions}
              states={locations.states} categories={categories} imageRequirements={imageRequirements}
              reservation={lastReservation}
              complimentaryGrant={activeGrant}
              subscriptions={(subscriptionsByAd.get(ad.id) ?? []).filter((item) =>
                item.state === "pending" || item.state === "active")}
              canPause={canPause} canResume={canResume} paymentConfigured={paymentConfigured}
              displayCurrency={displayCurrency} />
          </section>
        );
      })}
      {!adRows.length &&
        <p className="customer-ad-empty">No advertisements yet. New placement selection will become available when enabled inventory and current prices are configured.</p>}
      {adRows.length === 100 && <p>Showing your 100 most recent advertisements.</p>}
    </main>
  );
}

export default function CustomerAdvertisementsPage() {
  return (
    <Suspense fallback={<main className="page-wrap">Loading advertisements…</main>}>
      <AdvertisementsContent />
    </Suspense>
  );
}
