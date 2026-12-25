import { Suspense } from "react";
import { io } from "next/cache";
import Link from "next/link";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import { getCustomerSupportContext } from "@/lib/admin-customer-support";

type SearchParams = Promise<{ q?: string | string[] }>;

async function CustomerSearch({ searchParams }: { searchParams: SearchParams }) {
  await io();
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) redirect("/admin/login");
  if (await getCustomerSupportContext()) redirect("/admin/customers/manage");

  const params = await searchParams;
  const rawQuery = params.q;
  const query = typeof rawQuery === "string" ? rawQuery.trim() : "";
  let accounts: AdminDatabase["public"]["Functions"]["admin_search_customer_accounts"]["Returns"] = [];
  if (query.length >= 2 && query.length <= 200) {
    const result = await supabase.rpc("admin_search_customer_accounts", { p_query: query });
    if (result.error) throw new Error("Unable to search customer accounts.", { cause: result.error });
    accounts = result.data;
  }

  return (
    <main className="page-wrap application-page admin-customers-page">
      <div className="review-header">
        <h1>Customer management</h1>
        <Link href="/admin/applications">Administrator dashboard</Link>
      </div>
      <p>Search customer accounts by name, email, or account ID. Passwords and payment credentials are never displayed.</p>
      <form method="get" className="admin-customer-search">
        <label>
          Customer name, email, or ID
          <input name="q" type="search" minLength={2} maxLength={200} required defaultValue={query} />
        </label>
        <button type="submit">Search</button>
      </form>
      {query.length === 1 && <p role="alert">Enter at least two characters to search.</p>}
      {query.length >= 2 && (
        <section className="application-card">
          <h2>Search results</h2>
          {accounts.length ? (
            <ul className="admin-customer-results">
              {accounts.map((account) => (
                <li key={account.customer_user_id}>
                  <Link href={`/admin/customers/${account.customer_user_id}`}>
                    {account.full_name || account.email}
                  </Link>
                  <span>{account.email}</span>
                  <span>Account: {account.account_status}</span>
                  {account.deletion_state && <span>Deletion: {account.deletion_state}</span>}
                </li>
              ))}
            </ul>
          ) : <p>No customer accounts matched this search.</p>}
        </section>
      )}
    </main>
  );
}

export default function AdminCustomersPage({ searchParams }: { searchParams: SearchParams }) {
  return <Suspense fallback={<main className="page-wrap">Loading customer accounts…</main>}>
    <CustomerSearch searchParams={searchParams} />
  </Suspense>;
}
