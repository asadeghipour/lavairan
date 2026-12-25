import "server-only";
import type { PaymentCurrency, PaymentProvider } from "./contracts";
import { createHelcimProvider } from "./helcim-provider";

export type PaymentConfiguration = {
  provider: PaymentProvider;
  currency: PaymentCurrency;
  cronSecret: string;
};

export function getConfiguredCurrency(env: NodeJS.ProcessEnv = process.env): PaymentCurrency | null {
  return env.HELCIM_CURRENCY === "CAD" || env.HELCIM_CURRENCY === "USD"
    ? env.HELCIM_CURRENCY
    : null;
}

export function getPaymentConfiguration(env: NodeJS.ProcessEnv = process.env): PaymentConfiguration | null {
  const apiToken = env.HELCIM_API_TOKEN?.trim();
  const verifierToken = env.HELCIM_WEBHOOK_VERIFIER_TOKEN?.trim();
  const mode = env.HELCIM_MODE;
  const currency = getConfiguredCurrency(env);
  const cronSecret = env.PAYMENT_RENEWAL_CRON_SECRET;
  if (!apiToken || !verifierToken || (mode !== "test" && mode !== "live") ||
      (mode === "live" && env.NODE_ENV !== "production") ||
      currency === null || !cronSecret || cronSecret.length < 32) {
    return null;
  }
  const decodedVerifier = Buffer.from(verifierToken, "base64");
  if (decodedVerifier.length < 32 || decodedVerifier.toString("base64") !== verifierToken) return null;
  return {
    provider: createHelcimProvider({ apiToken, verifierToken, mode }),
    currency,
    cronSecret,
  };
}

export function isPaymentConfigured(env: NodeJS.ProcessEnv = process.env) {
  return getPaymentConfiguration(env) !== null;
}
