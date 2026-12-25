import { createServiceClient } from "@/lib/supabase/service";
import { getPaymentConfiguration } from "@/lib/payments/configuration";
import {
  findPaymentAttemptByInvoice,
  finalizeProviderTransaction,
  recordWebhookEvent,
} from "@/lib/payments/finalize-payment";
import { isRecord } from "@/lib/payments/http";

export async function POST(request: Request) {
  const rawBody = await request.text();
  if (rawBody.length > 12000) return Response.json({ error: "Webhook payload too large." }, { status: 413 });
  const configuration = getPaymentConfiguration();
  if (!configuration) return Response.json({ error: "Payment webhook is not configured." }, { status: 503 });
  if (!configuration.provider.verifyWebhook(rawBody, request.headers)) {
    return Response.json({ error: "Invalid webhook signature." }, { status: 401 });
  }

  let event: unknown;
  try {
    event = JSON.parse(rawBody) as unknown;
  } catch {
    return Response.json({ error: "Invalid webhook payload." }, { status: 400 });
  }
  if (!isRecord(event) || typeof event.type !== "string") {
    return Response.json({ error: "Invalid webhook event." }, { status: 400 });
  }
  const eventId = request.headers.get("webhook-id");
  if (!eventId || eventId.length > 200) return Response.json({ error: "Invalid webhook identifier." }, { status: 400 });
  if (event.type !== "cardTransaction") {
    const service = createServiceClient();
    await recordWebhookEvent(service, {
      provider: "helcim",
      eventId,
      eventType: event.type,
      transactionId: null,
      outcome: "ignored",
    });
    return new Response(null, { status: 204 });
  }

  const rawTransactionId = event.id;
  const transactionId = String(rawTransactionId ?? "");
  if (!/^\d{1,30}$/.test(transactionId)) {
    return Response.json({ error: "Invalid transaction identifier." }, { status: 400 });
  }

  const service = createServiceClient();
  let transaction;
  try {
    transaction = await configuration.provider.getTransaction(transactionId);
  } catch {
    await recordWebhookEvent(service, {
      provider: "helcim",
      eventId,
      eventType: event.type,
      transactionId,
      outcome: "retry",
    });
    return Response.json({ error: "Transaction verification is temporarily unavailable." }, { status: 503 });
  }

  let attempt;
  try {
    attempt = await findPaymentAttemptByInvoice(service, "helcim", transaction.invoiceNumber);
  } catch {
    return Response.json({ error: "Unable to resolve the payment attempt." }, { status: 503 });
  }
  if (!attempt) {
    await recordWebhookEvent(service, {
      provider: "helcim",
      eventId,
      eventType: event.type,
      transactionId,
      outcome: "ignored",
    });
    return new Response(null, { status: 204 });
  }

  try {
    await finalizeProviderTransaction(service, attempt, transaction);
  } catch {
    await recordWebhookEvent(service, {
      provider: "helcim",
      eventId,
      eventType: event.type,
      transactionId,
      outcome: "retry",
    });
    return Response.json({ error: "Payment finalization is temporarily unavailable." }, { status: 503 });
  }
  await recordWebhookEvent(service, {
    provider: "helcim",
    eventId,
    eventType: event.type,
    transactionId,
    outcome: "processed",
  });
  return new Response(null, { status: 204 });
}
