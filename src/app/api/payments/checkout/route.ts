import { randomUUID } from "node:crypto";
import { createClient } from "@/lib/supabase/server";
import { createServiceClient } from "@/lib/supabase/service";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";
import { getPaymentConfiguration } from "@/lib/payments/configuration";
import { isRecord, isSameOrigin, trustedClientIp } from "@/lib/payments/http";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function checkoutResponse(attempt: {
  id: string;
  checkout_token: string | null;
  session_expires_at: string | null;
}, status: number) {
  if (!attempt.checkout_token || !attempt.session_expires_at) {
    return Response.json({ error: "Secure checkout is initializing. Retry in a few moments." }, { status: 202 });
  }
  return Response.json({
    attemptId: attempt.id,
    checkoutToken: attempt.checkout_token,
    expiresAt: attempt.session_expires_at,
  }, { status });
}

export async function POST(request: Request) {
  if (!isSameOrigin(request)) return Response.json({ error: "Invalid request origin." }, { status: 403 });
  const rawBody = await request.text();
  if (rawBody.length > 12000) return Response.json({ error: "Checkout request is too large." }, { status: 413 });
  let payload: unknown;
  try {
    payload = JSON.parse(rawBody) as unknown;
  } catch {
    return Response.json({ error: "Invalid checkout request." }, { status: 400 });
  }
  if (!isRecord(payload) || typeof payload.purchaseId !== "string" ||
      !uuidPattern.test(payload.purchaseId) ||
      (payload.recurringConsent !== true && payload.recurringConsent !== false) ||
      (payload.termsVersion !== undefined && typeof payload.termsVersion !== "string") ||
      (payload.termsText !== undefined && typeof payload.termsText !== "string") ||
      (payload.renewalAmountCents !== undefined && typeof payload.renewalAmountCents !== "number")) {
    return Response.json({ error: "Invalid checkout request." }, { status: 400 });
  }

  const supabase = await createClient<CustomerDatabase>();
  const { data: auth, error: authError } = await supabase.auth.getUser();
  if (authError || !auth.user) return Response.json({ error: "Customer sign-in required." }, { status: 401 });
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) return Response.json({ error: "Unable to verify customer access." }, { status: 503 });
  if (!ready) return Response.json({ error: "An active customer session with required MFA is needed." }, { status: 403 });
  const configuration = getPaymentConfiguration();
  if (!configuration) return Response.json({ error: "Payment checkout is not configured." }, { status: 503 });

  const [purchaseResult, reservationResult, periodResult, profileResult] = await Promise.all([
    supabase.from("ad_purchases")
      .select("id, ad_id, plan_id, price_cents_paid, payment_verified")
      .eq("id", payload.purchaseId).eq("owner_id", auth.user.id).maybeSingle(),
    supabase.from("ad_reservations")
      .select("hold_expires_at, starts_at, status, page, position_type, coverage, strategy")
      .eq("purchase_id", payload.purchaseId).eq("owner_id", auth.user.id).maybeSingle(),
    supabase.from("ad_subscription_periods")
      .select("subscription_id, period_number")
      .eq("purchase_id", payload.purchaseId).maybeSingle(),
    supabase.from("profiles").select("full_name").eq("id", auth.user.id).maybeSingle(),
  ]);
  if (purchaseResult.error || reservationResult.error || periodResult.error || profileResult.error) {
    return Response.json({ error: "Unable to verify the reserved placement." }, { status: 503 });
  }
  const purchase = purchaseResult.data;
  const reservation = reservationResult.data;
  if (!purchase || !reservation || purchase.payment_verified || reservation.status !== "held" ||
      new Date(reservation.hold_expires_at).getTime() <= Date.now()) {
    return Response.json({ error: "This placement hold has expired or is no longer available." }, { status: 409 });
  }
  const subscriptionId = periodResult.data?.subscription_id ?? null;
  if (periodResult.data && periodResult.data.period_number !== 1) {
    return Response.json({ error: "Renewal payments are processed only under the existing recurring consent." }, { status: 409 });
  }
  if (subscriptionId && (!payload.recurringConsent || typeof payload.termsVersion !== "string" ||
      typeof payload.termsText !== "string" || payload.termsText.length > 8000 ||
      typeof payload.renewalAmountCents !== "number")) {
    return Response.json({ error: "Explicit recurring-payment consent is required before checkout." }, { status: 400 });
  }
  if (!subscriptionId && payload.recurringConsent) {
    return Response.json({ error: "Recurring consent does not apply to this fixed-duration placement." }, { status: 400 });
  }
  const customerIp = trustedClientIp(request.headers);
  if (subscriptionId && !customerIp) {
    return Response.json({ error: "Secure recurring checkout is unavailable because the trusted client IP is missing." }, { status: 503 });
  }

  const service = createServiceClient();
  const { data: existing, error: existingError } = await service.from("ad_payment_attempts")
    .select("id, status, checkout_token, session_expires_at, updated_at")
    .eq("purchase_id", purchase.id).maybeSingle();
  if (existingError) return Response.json({ error: "Unable to verify payment status." }, { status: 503 });
  if (existing) {
    if (existing.status === "pending") {
      if (existing.session_expires_at &&
          new Date(existing.session_expires_at).getTime() > Date.now()) {
        return checkoutResponse(existing, 200);
      }
      const { error } = await service.from("ad_payment_attempts").update({
        status: "uncertain",
        failure_code: "checkout_session_expired_unconfirmed",
        updated_at: new Date().toISOString(),
      }).eq("id", existing.id).eq("status", "pending");
      if (error) return Response.json({ error: "Unable to flag the expired payment for reconciliation." }, { status: 503 });
      return Response.json({
        error: "The checkout session expired before its result could be confirmed. Do not retry; the payment needs reconciliation.",
      }, { status: 409 });
    }
    if (existing.status === "initializing") {
      if (Date.now() - new Date(existing.updated_at).getTime() > 45000 && !existing.checkout_token) {
        const { error } = await service.from("ad_payment_attempts").update({
          status: "failed",
          failure_code: "checkout_initialization_interrupted",
          updated_at: new Date().toISOString(),
        }).eq("id", existing.id).eq("status", "initializing").is("checkout_token", null);
        if (error) return Response.json({ error: "Unable to recover secure checkout initialization." }, { status: 503 });
      }
      return checkoutResponse(existing, 202);
    }
    if (existing.status !== "failed") {
      return Response.json({ error: "This payment is already being processed or requires reconciliation." }, { status: 409 });
    }
  }

  let renewalAmountCents: number | null = null;
  if (subscriptionId) {
    const { data: quote, error: quoteError } = await supabase.rpc("get_ad_renewal_quote", {
      p_subscription_id: subscriptionId,
    });
    if (quoteError || !isRecord(quote) || typeof quote.amount_cents !== "number" ||
        typeof quote.terms_version !== "string" || typeof quote.terms !== "string" ||
        quote.amount_cents !== payload.renewalAmountCents ||
        quote.terms_version !== payload.termsVersion || quote.terms !== payload.termsText) {
      return Response.json({ error: "The recurring quote changed. Review the current amount and terms again." }, { status: 409 });
    }
    renewalAmountCents = quote.amount_cents;
  }

  const { data: advertisement, error: adError } = await supabase.from("advertisements")
    .select("title, content_status").eq("id", purchase.ad_id).eq("owner_id", auth.user.id).maybeSingle();
  if (adError || !advertisement || advertisement.content_status === "suspended") {
    return Response.json({ error: "Advertisement unavailable for checkout." }, { status: 409 });
  }

  let attemptId: string;
  let invoiceNumber: string;
  if (existing) {
    attemptId = existing.id;
    const { data: prior, error } = await service.from("ad_payment_attempts")
      .select("invoice_number")
      .eq("id", existing.id).single();
    if (error) return Response.json({ error: "Unable to load payment attempt." }, { status: 503 });
    invoiceNumber = prior.invoice_number;
    if (existing.status === "failed") {
      const { data: reset, error: resetError } = await service.from("ad_payment_attempts").update({
        status: "initializing",
        failure_code: null,
        checkout_token: null,
        secret_token: null,
        session_expires_at: null,
        updated_at: new Date().toISOString(),
      }).eq("id", existing.id).eq("status", "failed")
        .select("id").maybeSingle();
      if (resetError) return Response.json({ error: "Unable to retry secure checkout initialization." }, { status: 503 });
      if (!reset) {
        return Response.json({ error: "Checkout initialization is already in progress. Refresh the payment status." }, { status: 409 });
      }
    }
  } else {
    attemptId = randomUUID();
    invoiceNumber = `LAV-${randomUUID().replaceAll("-", "").toUpperCase()}`;
    const idempotencyKey = randomUUID();
    const { error } = await service.from("ad_payment_attempts").insert({
      id: attemptId,
      purchase_id: purchase.id,
      subscription_id: subscriptionId,
      owner_id: auth.user.id,
      provider: "helcim",
      operation: "checkout",
      status: "initializing",
      amount_cents: purchase.price_cents_paid,
      currency: configuration.currency,
      invoice_number: invoiceNumber,
      idempotency_key: idempotencyKey,
      customer_ip: customerIp,
    });
    if (error) {
      if (error.code === "23505") {
        return Response.json({ error: "Checkout was requested concurrently. Refresh the payment status before retrying." }, { status: 409 });
      }
      return Response.json({ error: "Unable to create the secure payment attempt." }, { status: 503 });
    }
  }

  if (subscriptionId && renewalAmountCents !== null) {
    const { error } = await supabase.rpc("set_ad_auto_renewal", {
      p_subscription_id: subscriptionId,
      p_enabled: true,
      p_consent_version: typeof payload.termsVersion === "string" ? payload.termsVersion : undefined,
      p_amount_cents: renewalAmountCents,
    });
    if (error) {
      await service.from("ad_payment_attempts").update({
        status: "failed",
        failure_code: "recurring_consent_not_recorded",
        updated_at: new Date().toISOString(),
      }).eq("id", attemptId);
      return Response.json({ error: "Recurring consent could not be recorded. Review the quote and try again." }, { status: 409 });
    }
  }

  const contactName = profileResult.data?.full_name?.trim() || auth.user.email || "LavaIran customer";
  const description = `LavaIran ${reservation.page} ${reservation.position_type} ${reservation.coverage} advertisement`;
  try {
    const session = await configuration.provider.createCheckout({
      amountCents: purchase.price_cents_paid,
      currency: configuration.currency,
      invoiceNumber,
      description: `${advertisement.title}: ${description}`.slice(0, 240),
      contactName: contactName.slice(0, 120),
      recurring: subscriptionId !== null,
    });
    const sessionExpiresAt = new Date(Math.min(
      Date.now() + 60 * 60 * 1000,
      new Date(reservation.hold_expires_at).getTime(),
    )).toISOString();
    const { data: updated, error: updateError } = await service.from("ad_payment_attempts").update({
      status: "pending",
      checkout_token: session.checkoutToken,
      secret_token: session.secretToken,
      session_expires_at: sessionExpiresAt,
      failure_code: null,
      updated_at: new Date().toISOString(),
    }).eq("id", attemptId).eq("status", "initializing")
      .select("id, checkout_token, session_expires_at").maybeSingle();
    if (updateError || !updated) {
      return Response.json({ error: "Secure checkout could not be started. Do not retry if the payment modal opened." }, { status: 503 });
    }
    return checkoutResponse(updated, 200);
  } catch (error) {
    console.error("Helcim checkout initialization failed:", error instanceof Error ? error.message : "unknown error");
    await service.from("ad_payment_attempts").update({
      status: "failed",
      checkout_token: null,
      secret_token: null,
      session_expires_at: null,
      failure_code: "checkout_initialization_failed",
      updated_at: new Date().toISOString(),
    }).eq("id", attemptId).eq("status", "initializing");
    return Response.json({ error: "Secure checkout is temporarily unavailable. No payment was confirmed." }, { status: 503 });
  }
}
