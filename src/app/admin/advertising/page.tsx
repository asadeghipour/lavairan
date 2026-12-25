import { Suspense } from "react";
import { io } from "next/cache";
import { redirect } from "next/navigation";
import type { SupabaseClient } from "@supabase/supabase-js";
import { AdminAdvertisingPanel } from "@/components/admin-advertising-panel";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";

type ActiveReservation = Pick<AdminDatabase["public"]["Tables"]["ad_reservations"]["Row"],
  "position_id" | "coverage" | "covered_states" | "state_id" | "status" |
  "hold_expires_at" | "expires_at" | "lane">;

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
}

async function loadActiveReservations(supabase: SupabaseClient<AdminDatabase>, now: string) {
  const result: ActiveReservation[] = [];
  const pageSize = 1000;
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await supabase.from("ad_reservations")
      .select("position_id, coverage, covered_states, state_id, status, hold_expires_at, expires_at, lane")
      .in("status", ["held", "confirmed"])
      .gt("expires_at", now)
      .order("position_id")
      .range(offset, offset + pageSize - 1);
    if (error) throw new Error("Unable to load current advertising reservations.", { cause: error });
    result.push(...data);
    if (data.length < pageSize) break;
  }
  return result;
}

async function AdvertisingManagement() {
  await io();
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  if (claimsError || !claims?.claims.sub) redirect("/admin/login");
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (adminError || !admin) redirect("/admin/login");

  const now = new Date();
  const nowIso = now.toISOString();
  const [
    positionsResult,
    requirementsResult,
    dimensionsResult,
    plansResult,
    pricesResult,
    discountResult,
    purchasesResult,
    reservations,
  ] = await Promise.all([
    supabase.from("ad_positions")
      .select("id, page, position_type, position_number, coverage, strategy, ad_size, enabled")
      .order("page").order("position_type").order("position_number"),
    supabase.from("ad_size_requirements").select("ad_size, width_px, height_px").order("ad_size"),
    supabase.from("ad_pricing_dimensions")
      .select("plan_id, page, position_type, ad_size, coverage, strategy, duration_days"),
    supabase.from("pricing_plans")
      .select("id, name, product_type_id, billing_model, billing_period, is_purchasable"),
    supabase.from("pricing")
      .select("id, plan_id, price_cents, valid_from, valid_until, created_at")
      .lte("valid_from", nowIso)
      .or(`valid_until.is.null,valid_until.gt.${nowIso}`)
      .order("valid_from", { ascending: false }),
    supabase.from("ad_annual_discount").select("discount_basis_points").eq("singleton", true).maybeSingle(),
    supabase.from("ad_purchases")
      .select("id, ad_id, starts_at, expires_at, price_cents_paid")
      .eq("payment_verified", true).eq("is_active", true)
      .lte("starts_at", nowIso).gt("expires_at", nowIso)
      .order("expires_at", { ascending: true }).limit(1000),
    loadActiveReservations(supabase, nowIso),
  ]);
  const positions = dataOrThrow(positionsResult, "Unable to load advertising positions.");
  const requirements = dataOrThrow(requirementsResult, "Unable to load image requirements.");
  const dimensions = dataOrThrow(dimensionsResult, "Unable to load advertising pricing dimensions.");
  const plans = dataOrThrow(plansResult, "Unable to load pricing plans.");
  const prices = dataOrThrow(pricesResult, "Unable to load current advertising prices.");
  if (discountResult.error) throw new Error("Unable to load annual discount settings.", { cause: discountResult.error });
  const discount = discountResult.data;
  const purchases = dataOrThrow(purchasesResult, "Unable to load active verified advertisements.");

  const productTypes = dataOrThrow(
    await supabase.from("product_types").select("id, name"),
    "Unable to load product types.",
  );
  const productNames = new Map(productTypes.map((product) => [product.id, product.name]));
  const planById = new Map(plans.map((plan) => [plan.id, plan]));
  const activePriceByPlan = new Map<string, (typeof prices)[number]>();
  for (const price of prices) {
    if (!activePriceByPlan.has(price.plan_id)) activePriceByPlan.set(price.plan_id, price);
  }
  const rates = dimensions.flatMap((dimension) => {
    const plan = planById.get(dimension.plan_id);
    const price = activePriceByPlan.get(dimension.plan_id);
    if (!plan || !price || dimension.duration_days !== null ||
        plan.billing_model !== "calendar_month" || !plan.is_purchasable ||
        productNames.get(plan.product_type_id) !== "Advertisement") return [];
    return [{
      planId: plan.id,
      page: dimension.page,
      positionType: dimension.position_type,
      adSize: dimension.ad_size,
      coverage: dimension.coverage,
      strategy: dimension.strategy,
      priceCents: price.price_cents,
      validFrom: price.valid_from,
    }];
  });

  const activeAdIds = [...new Set(purchases.map((purchase) => purchase.ad_id))];
  const advertisementRows = activeAdIds.length
    ? dataOrThrow(
      await supabase.from("advertisements").select("id, title, placement_type, content_status").in("id", activeAdIds),
      "Unable to load active advertisement details.",
    )
    : [];
  const adsById = new Map(advertisementRows.map((ad) => [ad.id, ad]));
  const activeAdvertisements = purchases.flatMap((purchase) => {
    const ad = adsById.get(purchase.ad_id);
    return ad && purchase.expires_at ? [{
      adId: ad.id,
      title: ad.title,
      page: ad.placement_type,
      status: ad.content_status,
      expiresAt: purchase.expires_at,
      priceCents: purchase.price_cents_paid,
    }] : [];
  });

  return (
    <AdminAdvertisingPanel
      positions={positions}
      reservations={reservations}
      requirements={requirements}
      rates={rates}
      discountBasisPoints={discount?.discount_basis_points ?? null}
      activeAdvertisements={activeAdvertisements}
      asOf={nowIso}
    />
  );
}

export default function AdminAdvertisingPage() {
  return (
    <Suspense fallback={<main className="page-wrap">Loading advertising management…</main>}>
      <AdvertisingManagement />
    </Suspense>
  );
}
