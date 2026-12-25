import { io } from "next/cache";
import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { ManageAsCustomerForm } from "@/components/admin-customer-support-controls";
import { getCustomerSupportContext } from "@/lib/admin-customer-support";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const instant = false;

function dataOrThrow<T>(result: { data: T | null; error: unknown }, message: string): T {
  if (result.error || result.data === null) throw new Error(message, { cause: result.error });
  return result.data;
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

  const [businesses, events, advertisements] = await Promise.all([
    supabase.from("businesses").select("id, name, content_status, created_at")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
    supabase.from("events").select("id, title, content_status, start_date")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
    supabase.from("advertisements").select("id, title, content_status, created_at")
      .eq("owner_id", customerId).order("created_at", { ascending: false }).limit(100),
  ]);
  for (const result of [businesses, events, advertisements]) {
    if (result.error) throw new Error("Unable to load the customer's owned content.", { cause: result.error });
  }
  const businessRows = dataOrThrow(businesses, "Unable to load customer businesses.");
  const eventRows = dataOrThrow(events, "Unable to load customer events.");
  const adRows = dataOrThrow(advertisements, "Unable to load customer advertisements.");
  const canStartSupport = account.account_status === "active" && account.deletion_state !== "completed";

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
        {canStartSupport ? (
          <ManageAsCustomerForm customerId={account.customer_user_id} />
        ) : (
          <p>Support mode is unavailable unless the account is active and not completed for deletion.</p>
        )}
      </section>

      <section className="application-card">
        <h2>Owned businesses ({businessRows.length})</h2>
        {businessRows.length ? <ul>{businessRows.map((item) =>
          <li key={item.id}>{item.name} — {item.content_status}</li>)}</ul> : <p>No businesses.</p>}
      </section>
      <section className="application-card">
        <h2>Owned events ({eventRows.length})</h2>
        {eventRows.length ? <ul>{eventRows.map((item) =>
          <li key={item.id}>{item.title} — {item.content_status} ({item.start_date})</li>)}</ul> : <p>No events.</p>}
      </section>
      <section className="application-card">
        <h2>Owned advertisements ({adRows.length})</h2>
        {adRows.length ? <ul>{adRows.map((item) =>
          <li key={item.id}>{item.title} — {item.content_status}</li>)}</ul> : <p>No advertisements.</p>}
      </section>
    </main>
  );
}
