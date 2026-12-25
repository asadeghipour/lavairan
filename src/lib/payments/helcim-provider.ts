import { createHmac, createHash, timingSafeEqual } from "node:crypto";
import type {
  CheckoutInitialization,
  CheckoutSession,
  PaymentCurrency,
  PaymentProvider,
  ProviderTransaction,
  SavedCardCharge,
} from "./contracts";

export type HelcimMode = "test" | "live";

export type HelcimProviderConfig = {
  apiToken: string;
  verifierToken: string;
  mode: HelcimMode;
};

type HelcimTransactionResponse = {
  transactionId?: string | number;
  status?: string;
  type?: string;
  amount?: string | number;
  currency?: string;
  invoiceNumber?: string;
  cardToken?: string;
  customerCode?: string;
  cardType?: string;
  cardNumber?: string | number;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function money(amountCents: number) {
  if (!Number.isSafeInteger(amountCents) || amountCents < 1) {
    throw new Error("Payment amount must be a positive number of cents.");
  }
  return amountCents / 100;
}

function amountInCents(value: string | number | undefined) {
  const raw = typeof value === "number" ? String(value) : value;
  if (!raw || !/^\d+(?:\.\d{1,2})?$/.test(raw)) return null;
  const [whole, fraction = ""] = raw.split(".");
  const cents = Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
  return Number.isSafeInteger(cents) && cents > 0 ? cents : null;
}

export function parseProviderTransaction(value: unknown): ProviderTransaction | null {
  if (!isRecord(value)) return null;
  const body = value as HelcimTransactionResponse;
  const transactionId = String(body.transactionId ?? "");
  const status = body.status;
  const type = body.type;
  const amountCents = amountInCents(body.amount);
  const currency = body.currency;
  const invoiceNumber = body.invoiceNumber;
  if (!/^\d{1,30}$/.test(transactionId) ||
      (status !== "APPROVED" && status !== "DECLINED") ||
      typeof type !== "string" || amountCents === null ||
      typeof currency !== "string" || typeof invoiceNumber !== "string") {
    return null;
  }
  const cardDigits = String(body.cardNumber ?? "").replace(/\D/g, "");
  return {
    transactionId,
    status,
    type,
    amountCents,
    currency,
    invoiceNumber,
    cardToken: typeof body.cardToken === "string" && body.cardToken.length <= 256
      ? body.cardToken
      : null,
    customerCode: typeof body.customerCode === "string" ? body.customerCode : null,
    cardBrand: typeof body.cardType === "string" ? body.cardType : null,
    cardLastFour: cardDigits.length >= 4 ? cardDigits.slice(-4) : null,
  };
}

function equalHex(left: string, right: string) {
  if (!/^[\da-f]{64}$/i.test(left) || !/^[\da-f]{64}$/i.test(right)) return false;
  const leftBuffer = Buffer.from(left, "hex");
  const rightBuffer = Buffer.from(right, "hex");
  return timingSafeEqual(leftBuffer, rightBuffer);
}

export function verifyHelcimCheckoutHash(
  data: Record<string, unknown>,
  receivedHash: string,
  secretToken: string,
) {
  if (!secretToken || !receivedHash) return false;
  const expected = createHash("sha256")
    .update(JSON.stringify(data) + secretToken, "utf8")
    .digest("hex");
  return equalHex(expected, receivedHash);
}

export function verifyHelcimWebhookSignature(
  rawBody: string,
  headers: Headers,
  verifierToken: string,
) {
  const webhookId = headers.get("webhook-id");
  const timestamp = headers.get("webhook-timestamp");
  const signatures = headers.get("webhook-signature");
  if (!webhookId || !/^\d+$/.test(timestamp ?? "") || !signatures || !verifierToken) return false;
  const secret = Buffer.from(verifierToken, "base64");
  if (secret.length === 0) return false;
  const content = `${webhookId}.${timestamp}.${rawBody}`;
  const expected = createHmac("sha256", secret).update(content, "utf8").digest();
  return signatures.split(/\s+/).some((entry) => {
    const [version, candidate] = entry.split(",", 2);
    if (version !== "v1" || !candidate) return false;
    const received = Buffer.from(candidate, "base64");
    return received.length === expected.length && timingSafeEqual(expected, received);
  });
}

export function createHelcimProvider(
  config: HelcimProviderConfig,
  fetcher: typeof fetch = fetch,
): PaymentProvider {
  const baseUrl = "https://api.helcim.com/v2";

  async function request(path: string, init: RequestInit) {
    const response = await fetcher(`${baseUrl}${path}`, {
      ...init,
      signal: AbortSignal.timeout(15000),
      headers: {
        accept: "application/json",
        "api-token": config.apiToken,
        ...init.headers,
      },
      cache: "no-store",
    });
    const raw = await response.text();
    let body: unknown = null;
    try {
      body = raw ? JSON.parse(raw) as unknown : null;
    } catch {
      throw new Error("Helcim returned an invalid response.");
    }
    if (!response.ok) {
      throw new Error(`Payment provider request failed (${response.status}).`);
    }
    return body;
  }

  return {
    async createCheckout(input: CheckoutInitialization): Promise<CheckoutSession> {
      const amount = money(input.amountCents);
      const payload: Record<string, unknown> = {
        paymentType: "purchase",
        amount,
        currency: input.currency satisfies PaymentCurrency,
        paymentMethod: "cc",
        confirmationScreen: true,
        invoiceRequest: {
          invoiceNumber: input.invoiceNumber,
          contactName: input.contactName,
          lineItems: [{
            description: input.description,
            quantity: 1,
            price: amount,
            total: amount,
          }],
        },
      };
      if (input.recurring) {
        payload.setAsDefaultPaymentMethod = 1;
        if (input.customerCode) {
          payload.customerCode = input.customerCode;
        } else {
          payload.customerRequest = { contactName: input.contactName };
        }
      }

      const body = await request("/helcim-pay/initialize", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(payload),
      });
      if (!isRecord(body) || typeof body.checkoutToken !== "string" ||
          typeof body.secretToken !== "string" || !body.checkoutToken || !body.secretToken) {
        throw new Error("Payment provider did not return checkout credentials.");
      }
      return { checkoutToken: body.checkoutToken, secretToken: body.secretToken };
    },

    async getTransaction(transactionId: string) {
      if (!/^\d{1,30}$/.test(transactionId)) throw new Error("Invalid provider transaction identifier.");
      const body = await request(`/card-transactions/${encodeURIComponent(transactionId)}`, {
        method: "GET",
      });
      const transaction = parseProviderTransaction(body);
      if (!transaction) throw new Error("Payment provider returned incomplete transaction details.");
      return transaction;
    },

    async chargeSavedCard(input: SavedCardCharge) {
      const body = await request("/payment/purchase", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "idempotency-key": input.idempotencyKey,
        },
        body: JSON.stringify({
          ipAddress: input.customerIp,
          ecommerce: true,
          currency: input.currency,
          amount: money(input.amountCents),
          ...(input.customerCode ? { customerCode: input.customerCode } : {}),
          invoiceNumber: input.invoiceNumber,
          cardData: { cardToken: input.cardToken },
        }),
      });
      const transaction = parseProviderTransaction(body);
      if (!transaction) throw new Error("Payment provider returned incomplete transaction details.");
      return transaction;
    },

    verifyCheckoutHash(data, hash, secretToken) {
      return verifyHelcimCheckoutHash(data, hash, secretToken);
    },

    verifyWebhook(rawBody, headers) {
      return verifyHelcimWebhookSignature(rawBody, headers, config.verifierToken);
    },
  };
}
