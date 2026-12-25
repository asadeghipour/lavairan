import { io } from "next/cache";
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { ManageAsCustomerForm } from "@/components/admin-customer-support-controls";
import { CustomerLifecycleForm } from "@/components/admin-customer-lifecycle-controls";
import { getCustomerSupportContext } from "@/lib/admin-customer-support";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const instant = false;

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
}

function formatUtc(value: string | null): string {
  return value
    ? new Date(value).toLocaleString("en-US", { timeZone: "UTC", dateStyle: "medium", timeStyle: "short" }) + " UTC"
    : "—";
}

export default async function AdminCustomerAccountPage({
  params,
}: {
  params: Promise<{ customerId: string }>;
}) {
  await io();
  const { customerId } = await params;
  if (!uuidPattern.test(customerId)) notFound();

  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) redirect("/admin/login");
  if (await getCustomerSupportContext()) redirect("/admin/customers/manage");

  const accountResult = await supabase.rpc("admin_get_customer_account", {
    p_customer_id: customerId,
  });
  if (accountResult.error) throw new Error("Unable to load the customer account.", { cause: accountResult.error });
  const account = accountResult.data[0];
  if (!account) notFound();

  const [businesses, events, advertisements, lifecycleHistory, grants, payments, reservations, positions] =
    await Promise.all([
    supabase.from("businesses").select("id, name, content_status, created_at")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
    supabase.from("events").select("id, title, content_status, start_date")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
    supabase.from("advertisements").select(
      "id, title, content_status, created_at, placement_type, ad_size, rotation_strategy, is_nationwide, region_id, state_id",
    )
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
    supabase.rpc("admin_get_customer_lifecycle_history", { p_customer_id: customerId }),
    supabase.from("complimentary_ad_grants")
      .select("id, ad_id, position_id, lane, starts_at, expires_at, status, reason")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
    supabase.rpc("admin_get_customer_payment_reconciliation", { p_customer_id: customerId }),
    supabase.from("ad_reservations")
      .select("id, ad_id, status, lifecycle_release_at, lifecycle_released_at, lifecycle_release_cancelled_at")
      .eq("owner_id", customerId).not("lifecycle_release_at", "is", null)
      .order("lifecycle_release_at", { ascending: false }).limit(100),
    supabase.from("ad_positions")
      .select("id, page, position_type, position_number, coverage, strategy, ad_size, enabled")
      .eq("enabled", true).not("ad_size", "is", null).order("page").order("position_number"),
  ]);
  for (const result of [
    businesses, events, advertisements, lifecycleHistory, grants, payments, reservations, positions,
  ]) {
    if (result.error) throw new Error("Unable to load the customer's owned content.", { cause: result.error });
  }
  const businessRows = dataOrThrow(businesses, "Unable to load customer businesses.");
  const eventRows = dataOrThrow(events, "Unable to load customer events.");
  const adRows = dataOrThrow(advertisements, "Unable to load customer advertisements.");
  const lifecycleRows = dataOrThrow(lifecycleHistory, "Unable to load customer lifecycle history.");
  const grantRows = dataOrThrow(grants, "Unable to load complimentary advertising grants.");
  const paymentRows = dataOrThrow(payments, "Unable to load payment reconciliation history.");
  const reservationRows = dataOrThrow(reservations, "Unable to load advertising reservation history.");
  const positionRows = dataOrThrow(positions, "Unable to load enabled advertising positions.");
  const listingResult = businessRows.length
    ? await supabase.from("business_listings")
      .select("id, business_id, tier, content_status")
      .in("business_id", businessRows.map((business) => business.id))
    : { data: [], error: null };
  if (listingResult.error) throw new Error("Unable to load the customer's business listings.", {
    cause: listingResult.error,
  });
  const listingRows = dataOrThrow(listingResult, "Unable to load customer business listings.");
  const canStartSupport = account.account_status === "active" && account.deletion_state !== "completed";
  const adTitles = new Map(adRows.map((ad) => [ad.id, ad.title]));

  return (
    <main className="page-wrap application-page admin-customers-page">
      <div className="review-header">
        <h1>Customer account</h1>
        <Link href="/admin/customers">Back to customer search</Link>
      </div>
      <section className="application-card">
        <h2>{account.full_name || account.email}</h2>
        <dl className="review-details">
          <div><dt>Email</dt><dd>{account.email}</dd></div>
          {account.phone && <div><dt>Phone</dt><dd>{account.phone}</dd></div>}
          <div><dt>Account status</dt><dd>{account.account_status}</dd></div>
          <div><dt>Deletion state</dt><dd>{account.deletion_state ?? "None"}</dd></div>
          <div><dt>Created</dt><dd>{new Date(account.created_at).toLocaleDateString("en-US")}</dd></div>
          <div><dt>Account ID</dt><dd>{account.customer_user_id}</dd></div>
        </dl>
        {account.account_status === "active" ? (
          <CustomerLifecycleForm mode="account-suspend" customerId={customerId} />
        ) : account.account_status === "suspended" ? (
          <CustomerLifecycleForm mode="account-reactivate" customerId={customerId} />
        ) : null}
        {canStartSupport ? (
          <ManageAsCustomerForm customerId={account.customer_user_id} />
        ) : (
          <p>Support mode is unavailable unless the account is active and not completed for deletion.</p>
        )}
      </section>

      <section className="application-card">
        <h2>Owned businesses ({businessRows.length})</h2>
        {businessRows.length ? <ul>{businessRows.map((item) => {
          const listing = listingRows.find((row) => row.business_id === item.id);
          return (
            <li key={item.id}>
              <strong>{item.name}</strong> — {item.content_status}
              <CustomerLifecycleForm
                mode={item.content_status === "suspended" ? "content-reactivate" : "content-suspend"}
                customerId={customerId} resourceType="business" resourceId={item.id} />
              {listing ? (
                <div>
                  <p>{listing.tier} directory listing — {listing.content_status}</p>
                  <CustomerLifecycleForm
                    mode={listing.content_status === "suspended" ? "content-reactivate" : "content-suspend"}
                    customerId={customerId} resourceType="business_listing" resourceId={listing.id} />
                </div>
              ) : null}
            </li>
          );
        })}</ul> : <p>No businesses.</p>}
      </section>
      <section className="application-card">
        <h2>Owned events ({eventRows.length})</h2>
        {eventRows.length ? <ul>{eventRows.map((item) => (
          <li key={item.id}>
            <strong>{item.title}</strong> — {item.content_status} ({item.start_date})
            <CustomerLifecycleForm
              mode={item.content_status === "suspended" ? "content-reactivate" : "content-suspend"}
              customerId={customerId} resourceType="event" resourceId={item.id} />
          </li>
        ))}</ul> : <p>No events.</p>}
      </section>
      <section className="application-card">
        <h2>Owned advertisements ({adRows.length})</h2>
        {adRows.length ? <ul>{adRows.map((item) => {
          const targetCoverage = item.is_nationwide ? "nationwide" : item.region_id ? "regional" : "state";
          const eligiblePositions = positionRows.filter((position) =>
            position.ad_size !== null &&
            position.page === item.placement_type &&
            position.ad_size === item.ad_size &&
            position.strategy === item.rotation_strategy &&
            (targetCoverage === "nationwide"
              ? position.coverage === "nationwide" || position.coverage === "flexible"
              : position.coverage === "regional" || position.coverage === "flexible"));
          return (
            <li key={item.id}>
              <strong>{item.title}</strong> — {item.content_status}
              <CustomerLifecycleForm
                mode={item.content_status === "suspended" ? "content-reactivate" : "content-suspend"}
                customerId={customerId} resourceType="advertisement" resourceId={item.id} />
              {canStartSupport && item.content_status !== "suspended" ? (
                <CustomerLifecycleForm
                  mode="complimentary-grant" customerId={customerId} adId={item.id}
                  positions={eligiblePositions} />
              ) : null}
            </li>
          );
        })}</ul> : <p>No advertisements.</p>}
      </section>
      <section className="application-card">
        <h2>Complimentary advertising history</h2>
        {grantRows.length ? <ul>{grantRows.map((grant) => (
          <li key={grant.id}>
            {adTitles.get(grant.ad_id) ?? "Advertisement"} — {grant.status}, position {grant.position_id}, lane {grant.lane};
            {" "}starts {formatUtc(grant.starts_at)}, expires {formatUtc(grant.expires_at)}. Reason: {grant.reason}
          </li>
        ))}</ul> : <p>No complimentary advertising grants.</p>}
      </section>
      <section className="application-card">
        <h2>Scheduled reservation releases</h2>
        {reservationRows.length ? <ul>{reservationRows.map((reservation) => (
          <li key={reservation.id}>
            {adTitles.get(reservation.ad_id) ?? "Advertisement"} — {reservation.status};
            {" "}scheduled {formatUtc(reservation.lifecycle_release_at)}
            {reservation.lifecycle_release_cancelled_at
              ? `; release cancelled ${formatUtc(reservation.lifecycle_release_cancelled_at)} after reactivation`
              : reservation.lifecycle_released_at
                ? `; released ${formatUtc(reservation.lifecycle_released_at)}`
                : ""}
          </li>
        ))}</ul> : <p>No scheduled reservation releases.</p>}
      </section>
      <section className="application-card">
        <h2>Payment records and reconciliation</h2>
        {paymentRows.length ? <ul>{paymentRows.map((payment, index) => (
          <li key={`${payment.payment_attempt_id}-${payment.flag_id ?? index}`}>
            {payment.operation} — {payment.payment_status}; {payment.currency} {(payment.amount_cents / 100).toFixed(2)};
            {" "}created {formatUtc(payment.created_at)}.
            {payment.flag_id ? (
              <p>
                {payment.flag_type} flag — {payment.resolved_at
                  ? `resolved ${formatUtc(payment.resolved_at)}: ${payment.resolution_note}`
                  : `open: ${payment.flag_reason}`}
              </p>
            ) : null}
            {!payment.resolved_at ? (
              <div>
                {(["uncertain", "late", "disputed"] as const)
                  .filter((flagType) => payment.flag_type !== flagType || payment.resolved_at !== null)
                  .map((flagType) => (
                    <CustomerLifecycleForm key={flagType} mode="payment-flag"
                      customerId={customerId} paymentAttemptId={payment.payment_attempt_id} flagType={flagType} />
                  ))}
                {payment.flag_id ? (
                  <CustomerLifecycleForm mode="payment-resolve" customerId={customerId} flagId={payment.flag_id} />
                ) : null}
              </div>
            ) : null}
          </li>
        ))}</ul> : <p>No recorded payment attempts.</p>}
        <p>Card details and payment credentials are not displayed.</p>
      </section>
      <section className="application-card">
        <h2>Lifecycle and audit history</h2>
        {lifecycleRows.length ? <ul>{lifecycleRows.map((entry) => (
          <li key={`${entry.record_kind}-${entry.record_id}-${entry.action}`}>
            {entry.record_kind}: {entry.action} — {entry.resource_type}
            {entry.resource_id ? ` ${entry.resource_id}` : ""}; {formatUtc(entry.created_at)}
            {entry.released_at ? `; released ${formatUtc(entry.released_at)}` : ""}
            {entry.reason ? `; reason: ${entry.reason}` : ""}
            {entry.record_kind === "audit" ? (
              <details>
                <summary>Audit details</summary>
                <pre>{JSON.stringify(entry.details, null, 2)}</pre>
              </details>
            ) : null}
          </li>
        ))}</ul> : <p>No lifecycle or audit history.</p>}
      </section>
    </main>
  );
}
