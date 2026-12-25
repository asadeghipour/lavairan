"use client";

import { useActionState } from "react";
import Link from "next/link";
import type { Database } from "@/types/database.types";
import {
  configureAdPosition,
  configureAdSizeRequirement,
  configureAdvertisingAnnualDiscount,
  configureAdvertisingMonthlyPrice,
  type AdminAdvertisingActionState,
} from "@/app/admin/advertising/actions";

type Position = Pick<Database["public"]["Tables"]["ad_positions"]["Row"],
  "id" | "page" | "position_type" | "position_number" | "coverage" | "strategy" | "ad_size" | "enabled">;
type Reservation = Pick<Database["public"]["Tables"]["ad_reservations"]["Row"],
  "position_id" | "coverage" | "covered_states" | "state_id" | "status" |
  "hold_expires_at" | "expires_at" | "lane">;
type Requirement = {
  ad_size: Database["public"]["Enums"]["ad_size"];
  width_px: number;
  height_px: number;
};
type Rate = {
  planId: string;
  page: string;
  positionType: string;
  adSize: Database["public"]["Enums"]["ad_size"];
  coverage: string;
  strategy: Database["public"]["Enums"]["ad_rotation_strategy"];
  priceCents: number;
  validFrom: string;
};
type ActiveAdvertisement = {
  adId: string;
  title: string;
  page: string;
  status: string;
  expiresAt: string;
  priceCents: number;
};
type MonthlyConfiguration = {
  key: string;
  label: string;
};

const initialState: AdminAdvertisingActionState = { success: false, message: "" };

const pageNames: Record<Position["page"], string> = {
  homepage: "Homepage",
  directory: "Directory",
  category: "Category pages",
  events: "Events",
};

const positionNames: Record<Position["position_type"], string> = {
  top_banner: "Top banner",
  left_sidebar: "Left sidebar",
  right_sidebar: "Right sidebar",
};

const coverageNames: Record<string, string> = {
  nationwide: "Nationwide",
  regional: "Regional",
  state: "State",
};

function formatUsd(cents: number) {
  return new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(cents / 100);
}

function formatDate(value: string) {
  return new Intl.DateTimeFormat("en-US", {
    dateStyle: "medium",
    timeStyle: "short",
    timeZone: "UTC",
  }).format(new Date(value)) + " UTC";
}

function isActiveReservation(reservation: Reservation, now: number) {
  if (new Date(reservation.expires_at).getTime() <= now) return false;
  if (reservation.status === "confirmed") return true;
  return reservation.status === "held" && new Date(reservation.hold_expires_at).getTime() > now;
}

function reservationLocation(reservation: Reservation) {
  if (reservation.coverage === "nationwide") return "Nationwide";
  if (reservation.coverage === "state") return `State ${reservation.state_id ?? "unknown"}`;
  const count = reservation.covered_states?.length ?? 0;
  return `Regional · ${count} ${count === 1 ? "state" : "states"}`;
}

function PositionForm({
  position,
  reservations,
  requirements,
  asOf,
}: {
  position: Position;
  reservations: Reservation[];
  requirements: Requirement[];
  asOf: string;
}) {
  const [state, action, pending] = useActionState(configureAdPosition, initialState);
  const asOfMs = new Date(asOf).getTime();
  const active = reservations.filter((reservation) => reservation.position_id === position.id &&
    isActiveReservation(reservation, asOfMs));
  const occupied = active.filter((reservation) => reservation.status === "confirmed");
  const held = active.filter((reservation) => reservation.status === "held");
  const capacity = position.strategy === "rotating" ? 3 : 1;
  const requirementSizes = new Set(requirements.map((requirement) => requirement.ad_size));

  function coverageStatus(coverage: "nationwide" | "regional" | "state") {
    const supported = position.coverage === "flexible" ||
      position.coverage === "nationwide" && coverage === "nationwide" ||
      position.coverage === "regional" && coverage !== "nationwide";
    if (!supported) return "Unavailable";
    const matches = active.filter((reservation) => reservation.coverage === coverage);
    const paid = matches.filter((reservation) => reservation.status === "confirmed").length;
    const reserved = matches.filter((reservation) => reservation.status === "held").length;
    if (paid && reserved) return `Occupied ${paid} · reserved ${reserved}`;
    if (paid) return `Occupied ${paid}`;
    if (reserved) return `Reserved ${reserved}`;
    return "Vacant";
  }

  return (
    <article id={`position-${position.id}`} className="application-card admin-ad-position-card">
      <div className="review-header">
        <h3>{positionNames[position.position_type]} #{position.position_number}</h3>
        <span className={position.enabled ? "admin-ad-enabled" : "admin-ad-disabled"}>
          {position.enabled ? "Enabled" : "Disabled"}
        </span>
      </div>
      <p>{position.strategy} placement · {position.coverage} inventory · {position.ad_size ?? "size not assigned"}</p>
      <p className="admin-ad-capacity">
        Occupied lanes {new Set(occupied.map((item) => item.lane)).size}/{capacity}
        {" · "}reserved lanes {new Set(held.map((item) => item.lane)).size}/{capacity}
      </p>
      <dl className="admin-ad-availability">
        {(["nationwide", "regional", "state"] as const).map((coverage) => (
          <div key={coverage}>
            <dt>{coverageNames[coverage]}</dt>
            <dd>{coverageStatus(coverage)}</dd>
          </div>
        ))}
      </dl>
      {active.length > 0 && (
        <ul className="admin-ad-reservations">
          {active.map((reservation, index) => (
            <li key={`${reservation.position_id}-${reservation.lane}-${reservation.status}-${index}`}>
              Lane {reservation.lane} · {reservationLocation(reservation)} ·
              {" "}{reservation.status === "confirmed" ? "occupied" : "reserved"} ·
              {" "}through {formatDate(reservation.expires_at)}
            </li>
          ))}
        </ul>
      )}
      <form className="application-form admin-ad-position-form" action={action}>
        <input type="hidden" name="positionId" value={position.id} />
        <label>
          Advertisement image size
          <select name="adSize" defaultValue={position.ad_size ?? ""}>
            <option value="">Not assigned</option>
            <option value="small">Small{requirementSizes.has("small") ? "" : " — dimensions not configured"}</option>
            <option value="medium">Medium{requirementSizes.has("medium") ? "" : " — dimensions not configured"}</option>
            <option value="large">Large{requirementSizes.has("large") ? "" : " — dimensions not configured"}</option>
          </select>
        </label>
        <label className="admin-ad-enable-control">
          <input type="checkbox" name="enabled" defaultChecked={position.enabled} />
          Enable this position
        </label>
        <label>
          Audit reason
          <input name="reason" maxLength={500} required />
        </label>
        <button disabled={pending}>{pending ? "Saving…" : "Save position"}</button>
        {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
      </form>
    </article>
  );
}

function PagePlacementPreview({ page, positions }: { page: Position["page"]; positions: Position[] }) {
  const groups = {
    top_banner: positions.filter((position) => position.position_type === "top_banner"),
    left_sidebar: positions.filter((position) => position.position_type === "left_sidebar"),
    right_sidebar: positions.filter((position) => position.position_type === "right_sidebar"),
  };
  function slot(position: Position) {
    return (
      <a key={position.id} href={`#position-${position.id}`}
        className={`admin-ad-preview-slot${position.enabled ? " is-enabled" : ""}`}>
        {positionNames[position.position_type]} #{position.position_number}
        <small>{position.enabled ? "Enabled" : "Disabled"} · {position.ad_size ?? "unassigned"}</small>
      </a>
    );
  }
  return (
    <div className="admin-ad-preview" aria-label={`${pageNames[page]} advertising layout preview`}>
      <strong>{pageNames[page]} page layout preview</strong>
      <div className="admin-ad-preview-banners">{groups.top_banner.map(slot)}</div>
      <div className="admin-ad-preview-columns">
        <aside>{groups.left_sidebar.map(slot)}</aside>
        <div className="admin-ad-preview-content">
          <b>{pageNames[page]} content</b>
          <span>Page content area</span>
        </div>
        <aside>{groups.right_sidebar.map(slot)}</aside>
      </div>
    </div>
  );
}

function SizeRequirementForm({ size, requirement }: { size: Requirement["ad_size"]; requirement?: Requirement }) {
  const [state, action, pending] = useActionState(configureAdSizeRequirement, initialState);
  return (
    <form className="application-form admin-ad-size-form" action={action}>
      <h3>{size} image</h3>
      {requirement ? <p>Current requirement: {requirement.width_px} × {requirement.height_px} pixels</p>
        : <p>No required pixel dimensions configured.</p>}
      <input type="hidden" name="adSize" value={size} />
      <div className="admin-ad-dimension-inputs">
        <label>Width (pixels)<input name="widthPx" type="number" min="1" max="4096"
          defaultValue={requirement?.width_px} required /></label>
        <label>Height (pixels)<input name="heightPx" type="number" min="1" max="4096"
          defaultValue={requirement?.height_px} required /></label>
      </div>
      <span>Up to 4,096 pixels per side and 12 megapixels.</span>
      <label>Audit reason<input name="reason" maxLength={500} required /></label>
      <button disabled={pending}>{pending ? "Saving…" : "Save dimensions"}</button>
      {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
    </form>
  );
}

function MonthlyPriceForm({ configurations }: { configurations: MonthlyConfiguration[] }) {
  const [state, action, pending] = useActionState(configureAdvertisingMonthlyPrice, initialState);
  return (
    <form className="application-form admin-ad-price-form" action={action}>
      <label>
        Configured inventory combination
        <select name="configuration" required defaultValue="">
          <option value="" disabled>Select a position and coverage</option>
          {configurations.map((configuration) => (
            <option key={configuration.key} value={configuration.key}>{configuration.label}</option>
          ))}
        </select>
      </label>
      <label>
        Monthly price (USD)
        <input name="price" type="number" min="0.01" step="0.01" required />
      </label>
      <p>Saving a changed amount creates a new version. Existing paid reservations keep their recorded price; pending renewal reservations may prevent an immediate change.</p>
      <label>Audit reason<input name="reason" maxLength={500} required /></label>
      <button disabled={pending || configurations.length === 0}>{pending ? "Saving…" : "Save monthly price"}</button>
      {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
    </form>
  );
}

function AnnualDiscountForm({ discountBasisPoints }: { discountBasisPoints: number | null }) {
  const [state, action, pending] = useActionState(configureAdvertisingAnnualDiscount, initialState);
  return (
    <form className="application-form admin-ad-price-form" action={action}>
      <p>{discountBasisPoints === null ? "No annual discount configured."
        : `Current annual discount: ${(discountBasisPoints / 100).toFixed(2)}%`}</p>
      <label>
        Annual discount (percent)
        <input name="discountPercent" type="number" min="0" max="99.99" step="0.01"
          defaultValue={discountBasisPoints === null ? "" : (discountBasisPoints / 100).toFixed(2)} required />
      </label>
      <p>Changing this setting does not alter existing prices or reservations. A customer’s recorded recurring consent is not raised automatically; changed renewal terms may require new consent.</p>
      <label>Audit reason<input name="reason" maxLength={500} required /></label>
      <button disabled={pending}>{pending ? "Saving…" : "Save annual discount"}</button>
      {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
    </form>
  );
}

export function AdminAdvertisingPanel({
  positions,
  reservations,
  requirements,
  rates,
  discountBasisPoints,
  activeAdvertisements,
  asOf,
}: {
  positions: Position[];
  reservations: Reservation[];
  requirements: Requirement[];
  rates: Rate[];
  discountBasisPoints: number | null;
  activeAdvertisements: ActiveAdvertisement[];
  asOf: string;
}) {
  const configurations = new Map<string, MonthlyConfiguration>();
  for (const position of positions) {
    if (!position.ad_size) continue;
    for (const coverage of position.coverage === "flexible"
      ? ["nationwide", "regional", "state"]
      : position.coverage === "nationwide" ? ["nationwide"] : ["regional", "state"]) {
      const key = [position.page, position.position_type, position.ad_size, coverage, position.strategy].join(":");
      configurations.set(key, {
        key,
        label: `${pageNames[position.page]} · ${positionNames[position.position_type]} #${position.position_number} · ${position.ad_size} · ${coverageNames[coverage]} · ${position.strategy}`,
      });
    }
  }
  const pages = ["homepage", "directory", "category", "events"] as const;
  const currentRequirements = new Map(requirements.map((requirement) => [requirement.ad_size, requirement]));

  return (
    <main className="page-wrap application-page admin-advertising-page">
      <div className="review-header">
        <h1>Advertising management</h1>
        <nav className="admin-ad-nav">
          <a href="/admin/applications">Applications</a>
          <a href="/admin/agreements">Agreements</a>
          <Link href="/admin/customers">Customers</Link>
        </nav>
      </div>
      <p>Manage inventory and versioned rates. Mutations require administrator MFA and are recorded in the audit log. Positions are never enabled automatically.</p>

      <section className="application-card">
        <h2>Placement inventory and availability</h2>
        {pages.map((page) => {
          const pagePositions = positions.filter((position) => position.page === page)
            .sort((a, b) => a.position_type.localeCompare(b.position_type) || a.position_number - b.position_number);
          return (
            <section className="admin-ad-page-section" key={page}>
              <h3>{pageNames[page]}</h3>
              <PagePlacementPreview page={page} positions={pagePositions} />
              <div className="admin-ad-position-grid">
                {pagePositions.map((position) => (
                  <PositionForm key={position.id} position={position} reservations={reservations}
                    requirements={requirements} asOf={asOf} />
                ))}
              </div>
            </section>
          );
        })}
      </section>

      <section className="application-card">
        <h2>Required advertisement image dimensions</h2>
        <p>Dimensions are exact for new advertisement uploads and limited to the supported image pixel bounds.</p>
        <div className="admin-ad-size-grid">
          {(["small", "medium", "large"] as const).map((size) => (
            <SizeRequirementForm key={size} size={size} requirement={currentRequirements.get(size)} />
          ))}
        </div>
      </section>

      <section className="application-card">
        <h2>Pricing configuration</h2>
        <div className="admin-ad-pricing-grid">
          <MonthlyPriceForm configurations={[...configurations.values()]} />
          <AnnualDiscountForm discountBasisPoints={discountBasisPoints} />
        </div>
        <h3>Current monthly price versions</h3>
        {rates.length ? (
          <div className="admin-ad-rate-list">
            {rates.map((rate) => (
              <article key={rate.planId}>
                <strong>{pageNames[rate.page as Position["page"]]} · {positionNames[rate.positionType as Position["position_type"]]} · {rate.adSize} · {coverageNames[rate.coverage]} · {rate.strategy}</strong>
                <span>{formatUsd(rate.priceCents)} per month · effective {formatDate(rate.validFrom)}</span>
              </article>
            ))}
          </div>
        ) : <p>No current monthly advertisement prices are configured.</p>}
      </section>

      <section className="application-card">
        <h2>Active verified advertisements</h2>
        {activeAdvertisements.length ? (
          <div className="admin-ad-active-list">
            {activeAdvertisements.map((ad) => (
              <article key={`${ad.adId}-${ad.expiresAt}`}>
                <strong>{ad.title}</strong>
                <span>{pageNames[ad.page as Position["page"]]} · {formatUsd(ad.priceCents)} ·
                  {" "}{ad.status === "published" ? "Published" : ad.status === "suspended" ? "Suspended by administrator" : "Paused"} ·
                  {" "}expires {formatDate(ad.expiresAt)}</span>
              </article>
            ))}
          </div>
        ) : <p>No active verified advertisements.</p>}
      </section>
      <p className="admin-ad-availability-note" aria-live="polite">
        Availability reflects confirmed reservations and unexpired holds as of {formatDate(asOf)}.
      </p>
    </main>
  );
}
