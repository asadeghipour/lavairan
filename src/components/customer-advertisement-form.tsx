"use client";

import { useActionState, useEffect, useState } from "react";
import { useFormStatus } from "react-dom";
import type { Database } from "@/types/database.types";
import { advertisementImageUrl } from "@/lib/advertisement-image-url";
import { customerAdOptionLabel, type CustomerAdOption } from "@/lib/customer-advertising";
import {
  cancelCustomerAdSubscriptionImmediately,
  saveCustomerAd,
  setCustomerAdStatus,
  stopCustomerAdAutoRenewal,
  type AdSaveState,
} from "@/app/customer/advertisements/actions";
import { CustomerAdCheckout } from "@/components/customer-ad-checkout";
import type { PaymentCurrency } from "@/lib/payments/contracts";

type Advertisement = Database["public"]["Tables"]["advertisements"]["Row"];
type Reservation = Pick<Database["public"]["Tables"]["ad_reservations"]["Row"],
  "id" | "plan_id" | "page" | "position_type" | "strategy" | "ad_size" | "coverage" |
  "status" | "hold_expires_at" | "starts_at" | "expires_at" | "created_at">;
type ComplimentaryGrant = Pick<Database["public"]["Tables"]["complimentary_ad_grants"]["Row"],
  "id" | "position_id" | "page" | "position_type" | "strategy" | "ad_size" |
  "coverage" | "starts_at" | "expires_at" | "status">;
type Subscription = Pick<Database["public"]["Tables"]["ad_subscriptions"]["Row"],
  "id" | "state" | "cadence" | "auto_renew" | "paid_through">;
type Region = { id: string; name: string };
type State = { id: number; name: string };
type Category = { id: string; name: string };
type ImageRequirement = {
  ad_size: Database["public"]["Enums"]["ad_size"];
  width_px: number;
  height_px: number;
};

function formOptionId(option: CustomerAdOption) {
  return `${option.positionId}:${option.planId}:${option.targetCoverage}`;
}

function findInitialOption(
  ad: Advertisement | undefined,
  reservation: Reservation | null,
  complimentaryGrant: ComplimentaryGrant | null,
  options: CustomerAdOption[],
) {
  if (reservation) {
    const fromReservation = options.find((option) => option.planId === reservation.plan_id &&
      option.page === reservation.page && option.positionType === reservation.position_type &&
      option.strategy === reservation.strategy && option.adSize === reservation.ad_size &&
      option.targetCoverage === reservation.coverage);
    if (fromReservation) return formOptionId(fromReservation);
  }
  if (complimentaryGrant) {
    const fromGrant = options.find((option) => option.positionId === complimentaryGrant.position_id &&
      option.page === complimentaryGrant.page && option.positionType === complimentaryGrant.position_type &&
      option.strategy === complimentaryGrant.strategy && option.adSize === complimentaryGrant.ad_size &&
      option.targetCoverage === complimentaryGrant.coverage);
    if (fromGrant) return formOptionId(fromGrant);
  }
  if (ad) {
    const coverage = ad.is_nationwide ? "nationwide"
      : ad.region_id ? "regional" : ad.state_id !== null ? "state" : null;
    const matching = options.find((option) => option.page === ad.placement_type &&
      option.adSize === ad.ad_size && option.strategy === ad.rotation_strategy &&
      option.targetCoverage === coverage);
    if (matching) return formOptionId(matching);
    return "";
  }
  return options[0] ? formOptionId(options[0]) : "";
}

function formatPrice(cents: number, currency: PaymentCurrency | null) {
  return currency
    ? new Intl.NumberFormat("en-US", { style: "currency", currency }).format(cents / 100)
    : "Currency not configured";
}

function SubmitButtons({
  isEditing,
  canReserve,
  canConvert,
  hasComplimentaryGrant,
  supportMode,
}: {
  isEditing: boolean;
  canReserve: boolean;
  canConvert: boolean;
  hasComplimentaryGrant: boolean;
  supportMode: boolean;
}) {
  const { pending } = useFormStatus();
  return (
    <div className="customer-ad-buttons">
      {supportMode ? (
        <button name="intent" value="save" disabled={pending}>
          {pending ? "Saving…" : "Save advertisement draft"}
        </button>
      ) : (
        <>
      <button name="intent" value="save" disabled={pending}>
        {pending ? "Saving…" : isEditing ? "Save changes" : "Save draft"}
      </button>
      <button className="customer-ad-reserve" name="intent" value="reserve" disabled={pending || !canReserve}>
        {pending ? "Saving…" : "Save and hold placement"}
      </button>
      {hasComplimentaryGrant && (
        <button className="customer-ad-reserve" name="intent" value="convert" disabled={pending || !canConvert}>
          {pending ? "Preparing conversion…" : "Convert complimentary placement to paid"}
        </button>
      )}
        </>
      )}
    </div>
  );
}

function PreviewSlot({
  title,
  content,
  landingUrl,
  imageUrl,
}: {
  title: string;
  content: string;
  landingUrl: string;
  imageUrl: string | null;
}) {
  return (
    <div className="customer-ad-preview-creative">
      <span className="ad-disclosure">Advertisement preview</span>
      {imageUrl ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={imageUrl} alt="" referrerPolicy="no-referrer" />
      ) : (
        <div className="customer-ad-preview-copy">
          <strong>{title || "Your advertisement title"}</strong>
          <span>{content || "Your advertisement description"}</span>
        </div>
      )}
      <small>{landingUrl || "Your website link"}</small>
    </div>
  );
}

export function CustomerAdvertisementForm({
  ad,
  options,
  regions,
  states,
  categories,
  imageRequirements,
  reservation,
  complimentaryGrant = null,
  subscriptions = [],
  canPause = false,
  canResume = false,
  paymentConfigured,
  displayCurrency,
  supportMode = false,
  supportAction,
}: {
  ad?: Advertisement;
  options: CustomerAdOption[];
  regions: Region[];
  states: State[];
  categories: Category[];
  imageRequirements: ImageRequirement[];
  reservation?: Reservation | null;
  complimentaryGrant?: ComplimentaryGrant | null;
  subscriptions?: Subscription[];
  canPause?: boolean;
  canResume?: boolean;
  paymentConfigured: boolean;
  displayCurrency: PaymentCurrency | null;
  supportMode?: boolean;
  supportAction?: typeof saveCustomerAd;
}) {
  const [state, action] = useActionState<AdSaveState, FormData>(supportAction ?? saveCustomerAd, {
    success: false,
    message: "",
  });
  const [optionId, setOptionId] = useState(() =>
    findInitialOption(ad, reservation ?? null, complimentaryGrant, options));
  const selectedOption = options.find((option) => formOptionId(option) === optionId) ?? null;
  const [cadence, setCadence] = useState<"monthly" | "annual">("monthly");
  const [regionId, setRegionId] = useState(ad?.region_id ?? "");
  const [stateId, setStateId] = useState(ad?.state_id === null || ad?.state_id === undefined ? "" : String(ad.state_id));
  const [categoryId, setCategoryId] = useState(ad?.category_id ?? "");
  const [title, setTitle] = useState(ad?.title ?? "");
  const [content, setContent] = useState(ad?.content ?? "");
  const [landingUrl, setLandingUrl] = useState(ad?.landing_url ?? "");
  const [imageUrl, setImageUrl] = useState(() => advertisementImageUrl(ad?.image_url ?? null));

  useEffect(() => {
    if (imageUrl?.startsWith("blob:")) return () => URL.revokeObjectURL(imageUrl);
  }, [imageUrl]);

  const suspended = ad?.content_status === "suspended";
  const supportReadOnly = supportMode && Boolean(ad && ad.content_status !== "draft");
  const canReserve = !supportMode && Boolean(selectedOption) && paymentConfigured;
  const canConvert = !supportMode && Boolean(complimentaryGrant && selectedOption &&
    selectedOption.positionId === complimentaryGrant.position_id &&
    selectedOption.page === complimentaryGrant.page &&
    selectedOption.positionType === complimentaryGrant.position_type &&
    selectedOption.strategy === complimentaryGrant.strategy &&
    selectedOption.adSize === complimentaryGrant.ad_size &&
    selectedOption.targetCoverage === complimentaryGrant.coverage) && paymentConfigured;
  const previewPage = selectedOption?.page ?? reservation?.page ?? ad?.placement_type ?? null;
  const previewPosition = selectedOption?.positionType ?? reservation?.position_type ?? null;
  const previewStrategy = selectedOption?.strategy ?? reservation?.strategy ?? ad?.rotation_strategy ?? null;
  const previewPlacementAvailable = previewPage !== null && previewPosition !== null;
  const imageSize = selectedOption?.adSize ?? ad?.ad_size ?? null;
  const imageRequirement = imageRequirements.find((item) => item.ad_size === imageSize);

  function changeOption(value: string) {
    setOptionId(value);
    const next = options.find((option) => formOptionId(option) === value);
    if (!next) return;
    setCadence("monthly");
    if (next.targetCoverage !== "regional") setRegionId("");
    if (next.targetCoverage !== "state") setStateId("");
    if (next.page !== "category") setCategoryId("");
  }

  function updateImage(file: File | undefined) {
    if (!file) return;
    setImageUrl(URL.createObjectURL(file));
  }

  return (
    <>
      <form className="application-form customer-ad-form" action={action}>
        {ad && <input type="hidden" name="adId" value={ad.id} />}
        {complimentaryGrant && <input type="hidden" name="grantId" value={complimentaryGrant.id} />}
        <fieldset disabled={suspended || supportReadOnly}>
          <label>
            Advertisement title
            <input name="title" value={title} onChange={(event) => setTitle(event.target.value)} maxLength={160} required />
          </label>
          <label>
            Advertisement description
            <textarea name="content" value={content} onChange={(event) => setContent(event.target.value)}
              maxLength={5000} rows={4} />
            <span>Up to 5,000 characters.</span>
          </label>
          <label>
            Website link
            <input name="landingUrl" type="url" value={landingUrl}
              onChange={(event) => setLandingUrl(event.target.value)} maxLength={2048} required />
            <span>Advertisements link directly to this website.</span>
          </label>
          <label>
            Advertisement image
            <input name="adImage" type="file" accept="image/png,image/jpeg"
              onChange={(event) => updateImage(event.target.files?.[0])} />
            <span>{imageRequirement
              ? `PNG or JPEG, up to 700 KB, exactly ${imageRequirement.width_px} × ${imageRequirement.height_px} pixels.`
              : "PNG or JPEG, up to 700 KB. Exact dimensions are not configured for this size yet."}</span>
          </label>

          <label>
            Placement and coverage
            <select name="optionId" value={optionId} onChange={(event) => changeOption(event.target.value)}
              required={!ad}>
              {ad && <option value="">Keep current placement (creative edits only)</option>}
              {options.map((option) => (
                <option key={option.id} value={formOptionId(option)}>{customerAdOptionLabel(option)}</option>
              ))}
            </select>
            <span>Only enabled positions with current configured prices appear here.</span>
          </label>

          {selectedOption && (
            <>
              {selectedOption.targetCoverage === "regional" && (
                <label>
                  Region
                  <select name="regionId" value={regionId} onChange={(event) => setRegionId(event.target.value)} required>
                    <option value="">Select a region</option>
                    {regions.map((region) => <option key={region.id} value={region.id}>{region.name}</option>)}
                  </select>
                </label>
              )}
              {selectedOption.targetCoverage === "state" && (
                <label>
                  State
                  <select name="stateId" value={stateId} onChange={(event) => setStateId(event.target.value)} required>
                    <option value="">Select a state</option>
                    {states.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
                  </select>
                </label>
              )}
              {selectedOption.page === "category" && (
                <label>
                  Category
                  <select name="categoryId" value={categoryId}
                    onChange={(event) => setCategoryId(event.target.value)} required>
                    <option value="">Select a category</option>
                    {categories.map((category) => <option key={category.id} value={category.id}>{category.name}</option>)}
                  </select>
                </label>
              )}
              <div className="customer-ad-pricing">
                <strong>Configured price</strong>
                <p>Enabled positions in this layout: {selectedOption.positionNumbers.map((number) => `#${number}`).join(", ")}</p>
                <p>Reservation checks live capacity and assigns an eligible position.</p>
                {selectedOption.billingModel === "calendar_month" ? (
                  <>
                    <p>Monthly: {formatPrice(selectedOption.priceCents, displayCurrency)}</p>
                    <p>Annual: {selectedOption.annualPriceCents === null
                      ? "Not configured"
                      : formatPrice(selectedOption.annualPriceCents, displayCurrency)}</p>
                    <label>
                      Billing option
                      <select name="cadence" value={cadence} onChange={(event) =>
                        setCadence(event.target.value === "annual" ? "annual" : "monthly")}>
                        <option value="monthly">Monthly — {formatPrice(selectedOption.priceCents, displayCurrency)}</option>
                        {selectedOption.annualPriceCents !== null &&
                          <option value="annual">Annual — {formatPrice(selectedOption.annualPriceCents, displayCurrency)}</option>}
                      </select>
                    </label>
                  </>
                ) : (
                  <>
                    <p>{formatPrice(selectedOption.priceCents, displayCurrency)} for {selectedOption.billingPeriod} days</p>
                    <input type="hidden" name="cadence" value="fixed" />
                  </>
                )}
              </div>
            </>
          )}

          <div className="customer-ad-preview">
            <div className="customer-ad-preview-heading">
              <strong>Placement preview</strong>
              <span>Illustrative only — not published and no payment has been made.</span>
            </div>
            <div className="customer-ad-preview-site">
              <div className="customer-ad-preview-site-header">LavaIran · {previewPage ?? "Website"}</div>
              <div className="customer-ad-preview-site-body">
                {previewPosition === "top_banner" ? (
                  <PreviewSlot title={title} content={content} landingUrl={landingUrl} imageUrl={imageUrl} />
                ) : <div className="customer-ad-preview-placeholder">Top banner area</div>}
                <div className="customer-ad-preview-content">
                  <span>Page content</span>
                  <span>Example content area</span>
                </div>
                <aside className={`customer-ad-preview-sidebar ${previewPosition === "left_sidebar" ? "is-selected" : ""}`}>
                  {previewPosition === "left_sidebar"
                    ? <PreviewSlot title={title} content={content} landingUrl={landingUrl} imageUrl={imageUrl} />
                    : "Left sidebar"}
                </aside>
                <aside className={`customer-ad-preview-sidebar ${previewPosition === "right_sidebar" ? "is-selected" : ""}`}>
                  {previewPosition === "right_sidebar"
                    ? <PreviewSlot title={title} content={content} landingUrl={landingUrl} imageUrl={imageUrl} />
                    : "Right sidebar"}
                </aside>
              </div>
              {previewStrategy === "rotating" &&
                <div className="customer-ad-rotation-note">Rotates every 10 seconds · Up to 3 advertisers per rotating slot</div>}
              {!previewPlacementAvailable &&
                <p className="customer-ad-preview-empty">Choose an enabled, priced placement to preview its location.</p>}
            </div>
          </div>

          {state.message && (
            <p className={state.success ? "application-message" : "application-error"} role="status" aria-live="polite">
              {state.message}
            </p>
          )}
          {supportMode ? (
            <p className="customer-ad-reservation-note">
              Support mode saves drafts only. It cannot reserve inventory, publish an advertisement, accept consent, or process payment.
            </p>
          ) : (
            <p className="customer-ad-reservation-note">
              A placement hold is temporary and unpaid. It remains unpublished until payment is verified by the server.
            </p>
          )}
          {!supportMode && !paymentConfigured && (
            <p className="customer-ad-unavailable" role="status">
              Secure checkout is disabled until Helcim is fully configured with server-side credentials and currency.
            </p>
          )}
          {supportReadOnly && <p role="status">Only an unpublished, unpaid, unreserved draft can be edited in support mode.</p>}
          {complimentaryGrant && !supportMode && (
            <p className="customer-ad-reservation-note">
              Complimentary advertising remains active until payment is verified. A successful conversion permanently ends this grant; it is never restored automatically.
            </p>
          )}
          <SubmitButtons isEditing={Boolean(ad)} canReserve={canReserve}
            canConvert={canConvert} hasComplimentaryGrant={Boolean(complimentaryGrant)}
            supportMode={supportMode} />
        </fieldset>
      </form>

      {!supportMode && state.purchaseId && <CustomerAdCheckout key={state.purchaseId}
        purchaseId={state.purchaseId} paymentConfigured={paymentConfigured} />}

      {!supportMode && ad && !suspended && subscriptions.length > 0 && (
        <section className="customer-ad-subscriptions" aria-label="Advertisement subscription controls">
          <h3>Subscription and renewal controls</h3>
          {subscriptions.map((subscription) => (
            <div className="application-card" key={subscription.id}>
              <p>{subscription.cadence} subscription — {subscription.state}</p>
              <p>Automatic renewal: {subscription.auto_renew ? "on" : "off"}</p>
              {subscription.paid_through && (
                <p>Paid through {new Intl.DateTimeFormat("en-US", {
                  dateStyle: "medium",
                  timeZone: "UTC",
                  timeZoneName: "short",
                }).format(new Date(subscription.paid_through))}</p>
              )}
              {subscription.auto_renew && (
                <form action={stopCustomerAdAutoRenewal}>
                  <input type="hidden" name="subscriptionId" value={subscription.id} />
                  <button>Stop automatic renewal</button>
                  <p>Your current verified paid period remains active through its recorded expiration.</p>
                </form>
              )}
              <form action={cancelCustomerAdSubscriptionImmediately}>
                <input type="hidden" name="subscriptionId" value={subscription.id} />
                <label>
                  <input type="checkbox" name="confirmImmediate" value="yes" required />
                  I understand this ends paid advertising immediately, releases eligible reservations, and does not issue a refund.
                </label>
                <button>Cancel subscription immediately</button>
              </form>
            </div>
          ))}
        </section>
      )}

      {!supportMode && ad && !suspended && (canPause || canResume) && (
        <div className="customer-ad-status-actions">
          {canPause && (
            <form action={setCustomerAdStatus}>
              <input type="hidden" name="adId" value={ad.id} />
              <input type="hidden" name="status" value="draft" />
              <button>Pause advertisement</button>
            </form>
          )}
          {canResume && (
            <form action={setCustomerAdStatus}>
              <input type="hidden" name="adId" value={ad.id} />
              <input type="hidden" name="status" value="published" />
              <button>Resume advertisement</button>
            </form>
          )}
        </div>
      )}
    </>
  );
}
