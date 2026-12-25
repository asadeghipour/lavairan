"use client";

import { useEffect, useRef, useState } from "react";
import Script from "next/script";
import type { CustomerPaymentQuote, PaymentCurrency } from "@/lib/payments/contracts";

type CheckoutSession = { attemptId: string; checkoutToken: string };

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function parseQuote(value: unknown): CustomerPaymentQuote | null {
  if (!isRecord(value) || typeof value.purchaseId !== "string" ||
      typeof value.title !== "string" || typeof value.amountCents !== "number" ||
      (value.currency !== "CAD" && value.currency !== "USD") ||
      typeof value.startsAt !== "string" || typeof value.holdExpiresAt !== "string" ||
      typeof value.billingPeriod !== "string" || value.expiresAt !== null && typeof value.expiresAt !== "string" ||
      !isRecord(value.placement) || typeof value.placement.page !== "string" ||
      typeof value.placement.position !== "string" || typeof value.placement.coverage !== "string" ||
      typeof value.placement.strategy !== "string" ||
      value.placement.adSize !== null && typeof value.placement.adSize !== "string" ||
      value.checkoutEnabled !== true) return null;
  let renewal: CustomerPaymentQuote["renewal"] = null;
  if (value.renewal !== null) {
    if (!isRecord(value.renewal) || typeof value.renewal.amountCents !== "number" ||
        typeof value.renewal.startsAt !== "string" || typeof value.renewal.expiresAt !== "string" ||
        typeof value.renewal.cadence !== "string" || typeof value.renewal.termsVersion !== "string" ||
        typeof value.renewal.terms !== "string") return null;
    renewal = {
      amountCents: value.renewal.amountCents,
      startsAt: value.renewal.startsAt,
      expiresAt: value.renewal.expiresAt,
      cadence: value.renewal.cadence,
      termsVersion: value.renewal.termsVersion,
      terms: value.renewal.terms,
    };
  }
  return {
    purchaseId: value.purchaseId,
    title: value.title,
    amountCents: value.amountCents,
    currency: value.currency,
    startsAt: value.startsAt,
    expiresAt: value.expiresAt,
    holdExpiresAt: value.holdExpiresAt,
    billingPeriod: value.billingPeriod,
    placement: {
      page: value.placement.page,
      position: value.placement.position,
      coverage: value.placement.coverage,
      strategy: value.placement.strategy,
      adSize: value.placement.adSize,
    },
    renewal,
    checkoutEnabled: true,
  };
}

function formatPrice(cents: number, currency: PaymentCurrency) {
  return new Intl.NumberFormat("en-US", { style: "currency", currency }).format(cents / 100);
}

function displayDate(value: string) {
  return new Intl.DateTimeFormat("en-US", {
    dateStyle: "medium",
    timeZone: "UTC",
    timeZoneName: "short",
  }).format(new Date(value));
}

async function responseJson(response: Response) {
  const body: unknown = await response.json();
  return isRecord(body) ? body : {};
}

export function CustomerAdCheckout({
  purchaseId,
  paymentConfigured,
}: {
  purchaseId: string;
  paymentConfigured: boolean;
}) {
  const [quote, setQuote] = useState<CustomerPaymentQuote | null>(null);
  const [quoteError, setQuoteError] = useState("");
  const [loadingQuote, setLoadingQuote] = useState(true);
  const [reloadQuote, setReloadQuote] = useState(0);
  const [consentChecked, setConsentChecked] = useState(false);
  const [session, setSession] = useState<CheckoutSession | null>(null);
  const [processing, setProcessing] = useState(false);
  const [message, setMessage] = useState("");
  const confirming = useRef(false);

  function refreshQuote() {
    setQuote(null);
    setQuoteError("");
    setLoadingQuote(true);
    setConsentChecked(false);
    setSession(null);
    setMessage("");
    setReloadQuote((value) => value + 1);
  }

  useEffect(() => {
    const controller = new AbortController();
    fetch("/api/payments/quote", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ purchaseId }),
      signal: controller.signal,
    }).then(async (response) => {
      const body = await responseJson(response);
      if (!response.ok) throw new Error(typeof body.error === "string" ? body.error : "Unable to load payment quote.");
      const parsed = parseQuote(body);
      if (!parsed) throw new Error("The payment quote was incomplete.");
      setQuote(parsed);
    }).catch((error: unknown) => {
      if (error instanceof DOMException && error.name === "AbortError") return;
      setQuoteError(error instanceof Error ? error.message : "Unable to load payment quote.");
    }).finally(() => {
      if (!controller.signal.aborted) setLoadingQuote(false);
    });
    return () => controller.abort();
  }, [purchaseId, reloadQuote]);

  useEffect(() => {
    if (!session) return;
    confirming.current = false;
    const listener = (event: MessageEvent<unknown>) => {
      if (event.origin !== "https://secure.helcim.app" ||
          !isRecord(event.data) ||
          event.data.eventName !== `helcim-pay-js-${session.checkoutToken}`) return;
      const iframe = document.getElementById("helcimPayIframe");
      if (iframe instanceof HTMLIFrameElement && event.source !== iframe.contentWindow) return;
      const status = event.data.eventStatus;
      if (status === "ABORTED") {
        window.removeHelcimPayIframe?.();
        setMessage("The payment was declined or cancelled. The advertisement remains unpublished. Check payment history before starting another payment.");
        return;
      }
      if (status === "HIDE") {
        setMessage("Checkout closed. If you submitted payment details, wait for the verified payment status before retrying.");
        return;
      }
      if (status !== "SUCCESS" || confirming.current) return;
      confirming.current = true;
      setProcessing(true);
      let result: unknown;
      try {
        if (typeof event.data.eventMessage !== "string") throw new Error("Missing provider result.");
        result = JSON.parse(event.data.eventMessage) as unknown;
      } catch {
        setProcessing(false);
        setMessage("The provider result could not be read. Check payment history before retrying.");
        return;
      }
      if (!isRecord(result) || !isRecord(result.data) ||
          !isRecord(result.data.data) || typeof result.data.hash !== "string") {
        setProcessing(false);
        setMessage("The provider result could not be verified. Check payment history before retrying.");
        return;
      }
      fetch("/api/payments/confirm", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          attemptId: session.attemptId,
          hash: result.data.hash,
          transactionData: result.data.data,
        }),
      }).then(async (response) => {
        const body = await responseJson(response);
        if (typeof body.message === "string") setMessage(body.message);
        else if (!response.ok) setMessage("Payment verification is pending. Do not retry; check payment history.");
        window.removeHelcimPayIframe?.();
      }).catch(() => {
        setMessage("Payment verification is pending. Do not retry; check payment history.");
      }).finally(() => setProcessing(false));
    };
    window.addEventListener("message", listener);
    return () => window.removeEventListener("message", listener);
  }, [session]);

  async function beginCheckout() {
    if (!quote || processing || Date.now() >= new Date(quote.holdExpiresAt).getTime()) {
      setMessage("This placement hold expired. Request a new hold before checkout.");
      return;
    }
    if (quote.renewal && !consentChecked) {
      setMessage("Explicit recurring-payment consent is required.");
      return;
    }
    setProcessing(true);
    setMessage("");
    try {
      const response = await fetch("/api/payments/checkout", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          purchaseId,
          recurringConsent: quote.renewal !== null,
          termsVersion: quote.renewal?.termsVersion,
          termsText: quote.renewal?.terms,
          renewalAmountCents: quote.renewal?.amountCents,
        }),
      });
      const body = await responseJson(response);
      if (!response.ok || response.status === 202) {
        setMessage(typeof body.error === "string"
          ? body.error
          : "Secure checkout is initializing. Wait briefly, then continue again.");
      } else if (typeof body.attemptId === "string" && typeof body.checkoutToken === "string") {
        setSession({ attemptId: body.attemptId, checkoutToken: body.checkoutToken });
        setMessage("Opening Helcim's secure hosted payment form.");
      } else {
        setMessage("Secure checkout returned an incomplete session. Refresh payment status before retrying.");
      }
    } catch {
      setMessage("Secure checkout is temporarily unavailable. No payment was confirmed.");
    } finally {
      setProcessing(false);
    }
  }

  function openProviderCheckout() {
    if (!session) return;
    if (typeof window.appendHelcimPayIframe !== "function") {
      setMessage("Helcim's secure payment form could not be loaded. No payment was taken.");
      return;
    }
    try {
      window.appendHelcimPayIframe(session.checkoutToken, true);
    } catch {
      setMessage("Helcim's secure payment form could not be opened. No payment was confirmed.");
    }
  }

  return (
    <section className="customer-ad-checkout" aria-labelledby="customer-ad-checkout-heading">
      <h3 id="customer-ad-checkout-heading">Review and pay</h3>
      {!paymentConfigured ? (
        <p role="status">Checkout is disabled until valid server-side Helcim configuration is available.</p>
      ) : loadingQuote ? (
        <p role="status">Loading the exact placement and billing quote…</p>
      ) : quoteError ? (
        <div role="alert">
          <p>{quoteError}</p>
          <button type="button" onClick={refreshQuote}>Refresh quote</button>
        </div>
      ) : quote ? (
        <>
          <dl>
            <dt>Advertisement</dt>
            <dd>{quote.title}</dd>
            <dt>Placement</dt>
            <dd>{quote.placement.page} · {quote.placement.position} · {quote.placement.coverage} · {quote.placement.strategy}</dd>
            <dt>Billing period</dt>
            <dd>{quote.billingPeriod}</dd>
            <dt>Initial payment</dt>
            <dd>{formatPrice(quote.amountCents, quote.currency)}</dd>
            <dt>Reserved dates</dt>
            <dd>{displayDate(quote.startsAt)} – {quote.expiresAt ? displayDate(quote.expiresAt) : "not configured"}</dd>
            <dt>Reservation hold expires</dt>
            <dd>{displayDate(quote.holdExpiresAt)}</dd>
          </dl>
          {quote.renewal && (
            <div className="customer-ad-recurring-terms">
              <h4>Recurring payment and renewal terms</h4>
              <p>
                Next {quote.renewal.cadence} renewal: {formatPrice(quote.renewal.amountCents, quote.currency)}
                {" "}on {displayDate(quote.renewal.startsAt)}.
              </p>
              <p>{quote.renewal.terms}</p>
              <label>
                <input type="checkbox" checked={consentChecked}
                  onChange={(event) => setConsentChecked(event.target.checked)} />
                I explicitly authorize recurring advertisement payments at the displayed renewal price under these terms.
              </label>
            </div>
          )}
          {message && <p role="status" aria-live="polite">{message}</p>}
          {quote.renewal && message.includes("quote changed") && (
            <button type="button" onClick={refreshQuote}>
              Refresh recurring price and terms
            </button>
          )}
          <button type="button" onClick={beginCheckout}
            disabled={processing || Boolean(quote.renewal && !consentChecked)}>
            {processing ? "Preparing secure checkout…" : "Continue to Helcim secure checkout"}
          </button>
          <p>Card details are entered only in Helcim&apos;s hosted payment form. LavaIran does not store card numbers or security codes.</p>
          {session && (
            <Script
              src="https://secure.helcim.app/helcim-pay/services/start.js"
              strategy="afterInteractive"
              onReady={openProviderCheckout}
              onError={() => setMessage("Helcim's secure payment form could not be loaded. No payment was taken.")}
            />
          )}
        </>
      ) : null}
    </section>
  );
}
