import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import fs from "node:fs";
import Module from "node:module";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const filename = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "src", "lib", "payments", "helcim-provider.ts");
const compiled = ts.transpileModule(fs.readFileSync(filename, "utf8"), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;
const providerModule = new Module(filename);
providerModule.filename = filename;
providerModule.paths = Module._nodeModulePaths(path.dirname(filename));
providerModule._compile(compiled, filename);
const {
  createHelcimProvider,
  parseProviderTransaction,
  verifyHelcimCheckoutHash,
  verifyHelcimWebhookSignature,
} = providerModule.exports;

const providerConfig = {
  apiToken: "mock-server-token",
  verifierToken: Buffer.from("mock-webhook-verifier-key-32-bytes").toString("base64"),
  mode: "test",
};

function providerWithResponse(body, inspect) {
  return createHelcimProvider(providerConfig, async (input, init) => {
    inspect?.(String(input), init);
    return new Response(JSON.stringify(body), { status: 200 });
  });
}

test("HelcimPay initialization uses the official API host and server API token", async () => {
  let observed;
  const provider = providerWithResponse({ checkoutToken: "public-checkout-token", secretToken: "server-secret" },
    (url, init) => { observed = { url, init }; });
  const checkout = await provider.createCheckout({
    amountCents: 12550,
    currency: "CAD",
    invoiceNumber: "LAV-ABC123",
    description: "Homepage top banner advertisement",
    contactName: "Synthetic Customer",
    recurring: true,
  });
  assert.deepEqual(checkout, { checkoutToken: "public-checkout-token", secretToken: "server-secret" });
  assert.equal(observed.url, "https://api.helcim.com/v2/helcim-pay/initialize");
  assert.equal(observed.init.headers["api-token"], providerConfig.apiToken);
  const payload = JSON.parse(observed.init.body);
  assert.equal(payload.amount, 125.5);
  assert.equal(payload.currency, "CAD");
  assert.equal(payload.invoiceRequest.invoiceNumber, "LAV-ABC123");
  assert.equal(payload.setAsDefaultPaymentMethod, 1);
  assert.deepEqual(payload.customerRequest, { contactName: "Synthetic Customer" });
  assert.equal("cardNumber" in payload, false);
  assert.equal("cvv" in payload, false);
});

test("transaction parsing accepts only exact two-decimal positive amounts", () => {
  const transaction = parseProviderTransaction({
    transactionId: 12345,
    status: "APPROVED",
    type: "purchase",
    amount: "12.34",
    currency: "CAD",
    invoiceNumber: "LAV-ABC123",
    cardNumber: "********1111",
    cardType: "VISA",
  });
  assert.equal(transaction.amountCents, 1234);
  assert.equal(transaction.cardLastFour, "1111");
  assert.equal(transaction.cardBrand, "VISA");
  assert.equal(parseProviderTransaction({
    transactionId: 12345,
    status: "APPROVED",
    type: "purchase",
    amount: "12.345",
    currency: "CAD",
    invoiceNumber: "LAV-ABC123",
  }), null);
});

test("transaction lookup uses only the requested transaction ID and rejects malformed provider data", async () => {
  const provider = providerWithResponse({
    transactionId: "12345",
    status: "DECLINED",
    type: "purchase",
    amount: "10.00",
    currency: "USD",
    invoiceNumber: "LAV-ABC123",
  }, (url) => assert.equal(url, "https://api.helcim.com/v2/card-transactions/12345"));
  const transaction = await provider.getTransaction("12345");
  assert.equal(transaction.status, "DECLINED");
  await assert.rejects(() => provider.getTransaction("bad-id"), /Invalid provider transaction/);
  const malformed = providerWithResponse({ status: "PENDING" });
  await assert.rejects(() => malformed.getTransaction("12345"), /incomplete transaction details/);
});

test("saved-card charges send the stored idempotency key and required IP without card data", async () => {
  let observed;
  const provider = providerWithResponse({
    transactionId: "12345",
    status: "APPROVED",
    type: "purchase",
    amount: "19.99",
    currency: "USD",
    invoiceNumber: "LAV-RENEWAL",
  }, (url, init) => { observed = { url, init }; });
  await provider.chargeSavedCard({
    amountCents: 1999,
    currency: "USD",
    invoiceNumber: "LAV-RENEWAL",
    idempotencyKey: "123e4567-e89b-12d3-a456-426614174000",
    cardToken: "provider-token-only",
    customerCode: "customer-42",
    customerIp: "192.0.2.10",
  });
  assert.equal(observed.url, "https://api.helcim.com/v2/payment/purchase");
  assert.equal(observed.init.headers["idempotency-key"], "123e4567-e89b-12d3-a456-426614174000");
  const payload = JSON.parse(observed.init.body);
  assert.equal(payload.ipAddress, "192.0.2.10");
  assert.equal(payload.cardData.cardToken, "provider-token-only");
  assert.equal("cardNumber" in payload.cardData, false);
  assert.equal("cvv" in payload.cardData, false);
});

test("HelcimPay result hashes and raw-body webhook signatures are verified", () => {
  const data = { amount: "10.00", invoiceNumber: "LAV-1", transactionId: "1" };
  const secretToken = "mock-checkout-secret";
  const hash = createHash("sha256").update(JSON.stringify(data) + secretToken).digest("hex");
  assert.equal(verifyHelcimCheckoutHash(data, hash, secretToken), true);
  assert.equal(verifyHelcimCheckoutHash(data, `${hash.slice(0, -1)}0`, secretToken), false);

  const verifier = Buffer.from("mock-webhook-verifier-key-32-bytes");
  const webhookId = "test-event-1";
  const timestamp = "1770000000";
  const rawBody = '{"type":"cardTransaction","id":12345}';
  const signature = createHmac("sha256", verifier)
    .update(`${webhookId}.${timestamp}.${rawBody}`).digest("base64");
  const headers = new Headers({
    "webhook-id": webhookId,
    "webhook-timestamp": timestamp,
    "webhook-signature": `v1,${signature}`,
  });
  assert.equal(verifyHelcimWebhookSignature(rawBody, headers, verifier.toString("base64")), true);
  assert.equal(verifyHelcimWebhookSignature(`${rawBody} `, headers, verifier.toString("base64")), false);
});
