import "server-only";
import type { ProviderTransaction } from "./contracts";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import type { createServiceClient } from "@/lib/supabase/service";
import { isRecord } from "@/lib/payments/http";

type PaymentAttempt = Pick<AdminDatabase["public"]["Tables"]["ad_payment_attempts"]["Row"],
  "id" | "purchase_id" | "subscription_id" | "owner_id" | "provider" | "invoice_number" |
  "amount_cents" | "currency">;
type ServiceClient = ReturnType<typeof createServiceClient>;

export async function finalizeProviderTransaction(
  service: ServiceClient,
  attempt: PaymentAttempt,
  transaction: ProviderTransaction,
) {
  const { data, error } = await service.rpc("finalize_ad_payment", {
    p_attempt_id: attempt.id,
    p_transaction_id: transaction.transactionId,
    p_transaction_status: transaction.status,
    p_transaction_type: transaction.type,
    p_invoice_number: transaction.invoiceNumber,
    p_amount_cents: transaction.amountCents,
    p_currency: transaction.currency,
    p_card_token: attempt.subscription_id ? transaction.cardToken : null,
    p_customer_code: attempt.subscription_id ? transaction.customerCode : null,
    p_card_brand: transaction.cardBrand,
    p_card_last_four: transaction.cardLastFour,
  });
  if (error) throw new Error("Unable to record the verified payment result.", { cause: error });
  if (!isRecord(data) || typeof data.status !== "string" || typeof data.success !== "boolean") {
    throw new Error("Payment verification returned an incomplete result.");
  }
  return { success: data.success, status: data.status };
}

export async function findPaymentAttemptByInvoice(
  service: ServiceClient,
  provider: string,
  invoiceNumber: string,
) {
  const { data, error } = await service.from("ad_payment_attempts")
    .select("id, purchase_id, subscription_id, owner_id, provider, invoice_number, amount_cents, currency")
    .eq("provider", provider)
    .eq("invoice_number", invoiceNumber)
    .maybeSingle();
  if (error) throw new Error("Unable to locate the payment attempt.", { cause: error });
  return data;
}

export async function recordWebhookEvent(
  service: ServiceClient,
  event: {
    provider: string;
    eventId: string;
    eventType: string;
    transactionId: string | null;
    outcome: "processed" | "ignored" | "retry";
  },
) {
  const { error } = await service.from("ad_payment_webhook_events").upsert({
    provider: event.provider,
    event_id: event.eventId,
    event_type: event.eventType,
    transaction_id: event.transactionId,
    outcome: event.outcome,
  }, { onConflict: "event_id" });
  if (error) throw new Error("Unable to record the payment event.", { cause: error });
}
