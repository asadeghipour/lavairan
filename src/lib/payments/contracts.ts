export type PaymentCurrency = "CAD" | "USD";

export type CheckoutInitialization = {
  amountCents: number;
  currency: PaymentCurrency;
  invoiceNumber: string;
  description: string;
  contactName: string;
  customerCode?: string;
  recurring: boolean;
};

export type CheckoutSession = {
  checkoutToken: string;
  secretToken: string;
};

export type ProviderTransaction = {
  transactionId: string;
  status: "APPROVED" | "DECLINED";
  type: string;
  amountCents: number;
  currency: string;
  invoiceNumber: string;
  cardToken: string | null;
  customerCode: string | null;
  cardBrand: string | null;
  cardLastFour: string | null;
};

export type SavedCardCharge = {
  amountCents: number;
  currency: PaymentCurrency;
  invoiceNumber: string;
  idempotencyKey: string;
  cardToken: string;
  customerCode: string | null;
  customerIp: string;
};

export type CustomerPaymentQuote = {
  purchaseId: string;
  title: string;
  amountCents: number;
  currency: PaymentCurrency;
  startsAt: string;
  expiresAt: string | null;
  holdExpiresAt: string;
  billingPeriod: string;
  placement: {
    page: string;
    position: string;
    coverage: string;
    strategy: string;
    adSize: string | null;
  };
  renewal: {
    amountCents: number;
    startsAt: string;
    expiresAt: string;
    cadence: string;
    termsVersion: string;
    terms: string;
  } | null;
  checkoutEnabled: true;
};

export type PaymentProvider = {
  createCheckout(input: CheckoutInitialization): Promise<CheckoutSession>;
  getTransaction(transactionId: string): Promise<ProviderTransaction>;
  chargeSavedCard(input: SavedCardCharge): Promise<ProviderTransaction>;
  verifyCheckoutHash(data: Record<string, unknown>, hash: string, secretToken: string): boolean;
  verifyWebhook(rawBody: string, headers: Headers): boolean;
};
