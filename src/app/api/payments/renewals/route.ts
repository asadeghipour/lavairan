import { randomUUID, timingSafeEqual } from "node:crypto";
import { isIP } from "node:net";
import { createServiceClient } from "@/lib/supabase/service";
import { getPaymentConfiguration } from "@/lib/payments/configuration";
import { finalizeProviderTransaction } from "@/lib/payments/finalize-payment";
import { isRecord } from "@/lib/payments/http";

function authorized(request: Request, secret: string) {
  const header = request.headers.get("authorization") ?? "";
  const supplied = header.startsWith("Bearer ") ? header.slice(7) : "";
  const expectedBuffer = Buffer.from(secret, "utf8");
  const suppliedBuffer = Buffer.from(supplied, "utf8");
  return expectedBuffer.length === suppliedBuffer.length &&
    timingSafeEqual(expectedBuffer, suppliedBuffer);
}

export async function POST(request: Request) {
  const configuration = getPaymentConfiguration();
  if (!configuration) return Response.json({ error: "Payment renewals are not configured." }, { status: 503 });
  if (!authorized(request, configuration.cronSecret)) {
    return Response.json({ error: "Unauthorized renewal request." }, { status: 401 });
  }

  const service = createServiceClient();
  const { data: due, error: dueError } = await service.rpc("get_due_ad_renewals");
  if (dueError) return Response.json({ error: "Unable to load due advertisement renewals." }, { status: 503 });

  let prepared = 0;
  let charged = 0;
  let declined = 0;
  let reconciled = 0;
  let deferred = 0;
  let stopped = 0;
  for (const item of due ?? []) {
    const purchaseId = item.purchase_id;
    if (!purchaseId) {
      const { data, error } = await service.rpc("reserve_calendar_ad_renewal", {
        p_subscription_id: item.subscription_id,
      });
      if (error || !data) {
        console.error("Unable to reserve an advertising renewal:", error?.code ?? "empty reservation");
        deferred++;
        continue;
      }
      prepared++;
      continue;
    }

    const { data: existingAttempt, error: existingAttemptError } = await service.from("ad_payment_attempts")
      .select("id, status, created_at")
      .eq("purchase_id", purchaseId).maybeSingle();
    if (existingAttemptError) {
      console.error("Unable to check for a prior renewal attempt:", existingAttemptError.code);
      deferred++;
      continue;
    }
    if (existingAttempt) {
      if (existingAttempt.status === "processing" &&
          Date.now() - new Date(existingAttempt.created_at).getTime() > 45000) {
        const { error } = await service.from("ad_payment_attempts").update({
          status: "uncertain",
          failure_code: "renewal_process_interrupted",
          updated_at: new Date().toISOString(),
        }).eq("id", existingAttempt.id).eq("status", "processing");
        if (error) console.error("Unable to flag an interrupted renewal:", error.code);
      }
      deferred++;
      continue;
    }

    const { data: chargeData, error: chargeError } = await service.rpc("get_calendar_ad_charge", {
      p_purchase_id: purchaseId,
    });
    if (chargeError || !isRecord(chargeData) ||
        typeof chargeData.owner_id !== "string" ||
        typeof chargeData.subscription_id !== "string" ||
        typeof chargeData.amount_cents !== "number" ||
        typeof chargeData.hold_expires_at !== "string" ||
        typeof chargeData.renewal !== "boolean" || chargeData.renewal !== true) {
      console.error("Unable to validate an advertising renewal charge:", chargeError?.code ?? "invalid charge quote");
      deferred++;
      continue;
    }
    if (new Date(chargeData.hold_expires_at).getTime() <= Date.now()) {
      deferred++;
      continue;
    }

    const { data: method, error: methodError } = await service.from("ad_payment_methods")
      .select("provider, customer_code, card_token, customer_ip")
      .eq("owner_id", chargeData.owner_id).maybeSingle();
    if (methodError) {
      console.error("Unable to load the saved advertising payment method:", methodError.code);
      deferred++;
      continue;
    }
    if (!method || method.provider !== "helcim" ||
        !method.card_token || !isIP(method.customer_ip)) {
      const { error } = await service.rpc("stop_ad_auto_renewal", {
        p_subscription_id: item.subscription_id,
      });
      if (error) {
        console.error("Unable to stop renewal without a usable payment method:", error.code);
        deferred++;
      } else {
        stopped++;
      }
      continue;
    }

    const attemptId = randomUUID();
    const invoiceNumber = `LAV-${randomUUID().replaceAll("-", "").toUpperCase()}`;
    const idempotencyKey = randomUUID();
    const { error: insertError } = await service.from("ad_payment_attempts").insert({
      id: attemptId,
      purchase_id: purchaseId,
      subscription_id: item.subscription_id,
      owner_id: chargeData.owner_id,
      provider: "helcim",
      operation: "renewal",
      status: "processing",
      amount_cents: chargeData.amount_cents,
      currency: configuration.currency,
      invoice_number: invoiceNumber,
      idempotency_key: idempotencyKey,
      customer_ip: method.customer_ip,
    });
    if (insertError) {
      if (insertError.code !== "23505") {
        console.error("Unable to create the renewal payment attempt:", insertError.code);
        deferred++;
      }
      continue;
    }

    const { data: chargeAuthorized, error: authorizationError } = await service.rpc(
      "claim_ad_renewal_charge",
      { p_attempt_id: attemptId },
    );
    if (authorizationError) {
      console.error("Unable to authorize the renewal immediately before charging:", authorizationError.code);
      deferred++;
      continue;
    }
    if (chargeAuthorized !== true) {
      stopped++;
      continue;
    }

    try {
      const transaction = await configuration.provider.chargeSavedCard({
        amountCents: chargeData.amount_cents,
        currency: configuration.currency,
        invoiceNumber,
        idempotencyKey,
        cardToken: method.card_token,
        customerCode: method.customer_code,
        customerIp: method.customer_ip,
      });
      const verifiedTransaction = await configuration.provider.getTransaction(transaction.transactionId);
      if (verifiedTransaction.transactionId !== transaction.transactionId) {
        throw new Error("Provider transaction identity did not match.");
      }
      const outcome = await finalizeProviderTransaction(service, {
        id: attemptId,
        purchase_id: purchaseId,
        subscription_id: item.subscription_id,
        owner_id: chargeData.owner_id,
        provider: "helcim",
        invoice_number: invoiceNumber,
        amount_cents: chargeData.amount_cents,
        currency: configuration.currency,
      }, verifiedTransaction);
      if (outcome.status === "approved") charged++;
      else if (outcome.status === "declined") declined++;
      else reconciled++;
    } catch (error) {
      console.error("Advertising renewal result is uncertain; the charge will not be retried automatically:",
        error instanceof Error ? error.message : "unknown error");
      await service.from("ad_payment_attempts").update({
        status: "uncertain",
        failure_code: "provider_result_uncertain",
        updated_at: new Date().toISOString(),
      }).eq("id", attemptId).neq("status", "approved");
      deferred++;
    }
  }

  return Response.json({ prepared, charged, declined, reconciled, deferred, stopped });
}
