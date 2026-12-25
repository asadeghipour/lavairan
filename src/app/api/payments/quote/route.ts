import { createClient } from "@/lib/supabase/server";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";
import { getPaymentConfiguration } from "@/lib/payments/configuration";
import { isRecord, isSameOrigin } from "@/lib/payments/http";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function POST(request: Request) {
  if (!isSameOrigin(request)) return Response.json({ error: "Invalid request origin." }, { status: 403 });
  const rawBody = await request.text();
  if (rawBody.length > 2000) return Response.json({ error: "Quote request is too large." }, { status: 413 });
  let payload: unknown;
  try {
    payload = JSON.parse(rawBody) as unknown;
  } catch {
    return Response.json({ error: "Invalid quote request." }, { status: 400 });
  }
  if (!isRecord(payload) || typeof payload.purchaseId !== "string" || !uuidPattern.test(payload.purchaseId)) {
    return Response.json({ error: "Invalid quote request." }, { status: 400 });
  }

  const supabase = await createClient<CustomerDatabase>();
  const { data: auth, error: authError } = await supabase.auth.getUser();
  if (authError || !auth.user) return Response.json({ error: "Customer sign-in required." }, { status: 401 });
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) return Response.json({ error: "Unable to verify customer access." }, { status: 503 });
  if (!ready) return Response.json({ error: "An active customer session with required MFA is needed." }, { status: 403 });
  const configuration = getPaymentConfiguration();
  if (!configuration) return Response.json({ error: "Payment checkout is not configured." }, { status: 503 });

  const [purchaseResult, reservationResult, periodResult] = await Promise.all([
    supabase.from("ad_purchases")
      .select("id, ad_id, plan_id, price_cents_paid, starts_at, expires_at, payment_verified")
      .eq("id", payload.purchaseId).eq("owner_id", auth.user.id).maybeSingle(),
    supabase.from("ad_reservations")
      .select("status, hold_expires_at, starts_at, expires_at, page, position_type, coverage, strategy, ad_size, duration_days")
      .eq("purchase_id", payload.purchaseId).eq("owner_id", auth.user.id).maybeSingle(),
    supabase.from("ad_subscription_periods")
      .select("subscription_id, period_number")
      .eq("purchase_id", payload.purchaseId).maybeSingle(),
  ]);
  if (purchaseResult.error || reservationResult.error || periodResult.error) {
    return Response.json({ error: "Unable to verify the reserved placement." }, { status: 503 });
  }
  const purchase = purchaseResult.data;
  const reservation = reservationResult.data;
  if (!purchase || !reservation || purchase.payment_verified ||
      reservation.status !== "held" || new Date(reservation.hold_expires_at).getTime() <= Date.now()) {
    return Response.json({ error: "This placement hold has expired or is no longer available." }, { status: 409 });
  }

  let renewal: {
    amountCents: number;
    startsAt: string;
    expiresAt: string;
    cadence: string;
    termsVersion: string;
    terms: string;
  } | null = null;
  if (periodResult.data) {
    if (periodResult.data.period_number !== 1) {
      return Response.json({ error: "This payment period cannot be checked out directly." }, { status: 409 });
    }
    const { data, error } = await supabase.rpc("get_ad_renewal_quote", {
      p_subscription_id: periodResult.data.subscription_id,
    });
    if (error || !isRecord(data) || typeof data.amount_cents !== "number" ||
        typeof data.starts_at !== "string" || typeof data.expires_at !== "string" ||
        typeof data.cadence !== "string" || typeof data.terms_version !== "string" ||
        typeof data.terms !== "string") {
      return Response.json({ error: "Configured recurring terms and renewal pricing are required before checkout." }, { status: 409 });
    }
    renewal = {
      amountCents: data.amount_cents,
      startsAt: data.starts_at,
      expiresAt: data.expires_at,
      cadence: data.cadence,
      termsVersion: data.terms_version,
      terms: data.terms,
    };
  }

  const { data: advertisement, error: advertisementError } = await supabase.from("advertisements")
    .select("title")
    .eq("id", purchase.ad_id).eq("owner_id", auth.user.id).maybeSingle();
  if (advertisementError) return Response.json({ error: "Unable to verify the advertisement." }, { status: 503 });
  if (!advertisement) return Response.json({ error: "Advertisement unavailable." }, { status: 404 });

  return Response.json({
    purchaseId: purchase.id,
    title: advertisement.title,
    amountCents: purchase.price_cents_paid,
    currency: configuration.currency,
    startsAt: purchase.starts_at,
    expiresAt: purchase.expires_at,
    holdExpiresAt: reservation.hold_expires_at,
    billingPeriod: renewal?.cadence ?? `${reservation.duration_days ?? "Configured"} days`,
    placement: {
      page: reservation.page,
      position: reservation.position_type,
      coverage: reservation.coverage,
      strategy: reservation.strategy,
      adSize: reservation.ad_size,
    },
    renewal,
    checkoutEnabled: true,
  });
}
