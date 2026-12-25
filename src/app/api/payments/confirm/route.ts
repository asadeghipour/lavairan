import { createClient } from "@/lib/supabase/server";
import { createServiceClient } from "@/lib/supabase/service";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";
import { getPaymentConfiguration } from "@/lib/payments/configuration";
import { finalizeProviderTransaction } from "@/lib/payments/finalize-payment";
import { isRecord, isSameOrigin } from "@/lib/payments/http";

export async function POST(request: Request) {
  if (!isSameOrigin(request)) return Response.json({ error: "Invalid request origin." }, { status: 403 });
  const rawBody = await request.text();
  if (rawBody.length > 24000) return Response.json({ error: "Payment response is too large." }, { status: 413 });
  let payload: unknown;
  try {
    payload = JSON.parse(rawBody) as unknown;
  } catch {
    return Response.json({ error: "Invalid payment response." }, { status: 400 });
  }
  if (!isRecord(payload) || typeof payload.attemptId !== "string" ||
      typeof payload.hash !== "string" || !isRecord(payload.transactionData)) {
    return Response.json({ error: "Invalid payment response." }, { status: 400 });
  }

  const supabase = await createClient<CustomerDatabase>();
  const { data: auth, error: authError } = await supabase.auth.getUser();
  if (authError || !auth.user) return Response.json({ error: "Customer sign-in required." }, { status: 401 });
  const { data: ready, error: readyError } = await supabase.rpc("customer_session_ready");
  if (readyError) return Response.json({ error: "Unable to verify customer access." }, { status: 503 });
  if (!ready) return Response.json({ error: "An active customer session with required MFA is needed." }, { status: 403 });

  const configuration = getPaymentConfiguration();
  if (!configuration) return Response.json({ error: "Payment checkout is not configured." }, { status: 503 });
  const service = createServiceClient();
  const { data: attempt, error: attemptError } = await service.from("ad_payment_attempts")
    .select("id, purchase_id, subscription_id, owner_id, provider, invoice_number, amount_cents, currency, secret_token, status")
    .eq("id", payload.attemptId).eq("owner_id", auth.user.id).maybeSingle();
  if (attemptError) return Response.json({ error: "Unable to verify the payment attempt." }, { status: 503 });
  if (!attempt || attempt.provider !== "helcim") {
    return Response.json({ error: "Payment attempt unavailable." }, { status: 404 });
  }
  if (attempt.status === "approved" || attempt.status === "reconciliation_required") {
    return Response.json({ status: attempt.status, success: attempt.status === "approved" });
  }
  if (!attempt.secret_token ||
      !configuration.provider.verifyCheckoutHash(payload.transactionData, payload.hash, attempt.secret_token)) {
    return Response.json({ error: "Payment response verification failed." }, { status: 400 });
  }

  const transactionId = String(payload.transactionData.transactionId ?? "");
  if (!/^\d{1,30}$/.test(transactionId)) {
    return Response.json({ error: "Payment transaction could not be verified." }, { status: 400 });
  }

  let transaction;
  try {
    transaction = await configuration.provider.getTransaction(transactionId);
  } catch {
    const { error: statusError } = await service.from("ad_payment_attempts").update({
      status: "uncertain",
      failure_code: "transaction_lookup_unavailable",
      updated_at: new Date().toISOString(),
    }).eq("id", attempt.id).neq("status", "approved");
    if (statusError) {
      return Response.json({ error: "Payment verification is unavailable. Check payment history before retrying." }, { status: 503 });
    }
    return Response.json({
      status: "uncertain",
      message: "We are confirming the payment securely. Do not retry this checkout.",
    }, { status: 202 });
  }

  try {
    const outcome = await finalizeProviderTransaction(service, attempt, transaction);
    return Response.json({
      status: outcome.status,
      success: outcome.success,
      message: outcome.success
        ? "Payment verified. Your advertisement is activated if its reservation is still valid."
        : outcome.status === "declined"
          ? "The payment was declined. The advertisement remains unpublished."
          : "Payment needs reconciliation. The advertisement remains unpublished.",
    }, { status: outcome.status === "reconciliation_required" ? 202 : 200 });
  } catch {
    return Response.json({
      status: "uncertain",
      message: "We are confirming the payment securely. Do not retry this checkout.",
    }, { status: 202 });
  }
}
