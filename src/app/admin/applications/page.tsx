import { Suspense } from "react";
import { io } from "next/cache";
import Link from "next/link";
import { redirect } from "next/navigation";
import { ApplicationReviewControls, InvitationRetryControls } from "@/components/application-review-controls";
import { categoryName } from "@/lib/categories";
import { getCategories, getLocations } from "@/lib/supabase/public-data";
import type { AdminDatabase } from "@/lib/supabase/admin-database";
import { createClient } from "@/lib/supabase/server";

async function signOut() {
  "use server";
  const supabase = await createClient();
  const { error } = await supabase.auth.signOut();
  if (error) throw new Error("Unable to sign out.", { cause: error });
  redirect("/admin/login");
}

async function ApplicationsContent() {
  await io();
  const supabase = await createClient<AdminDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  if (claimsError || !claims?.claims.sub) redirect("/admin/login");
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (adminError || !admin) redirect("/admin/login");

  const [locations, categories] = await Promise.all([getLocations(), getCategories()]);
  const applications: AdminDatabase["public"]["Tables"]["customer_applications"]["Row"][] = [];
  const pageSize = 200;
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await supabase.from("customer_applications").select("*")
      .in("status", ["pending", "approved"]).order("created_at").order("id").range(offset, offset + pageSize - 1);
    if (error) throw new Error("Unable to load applications.", { cause: error });
    applications.push(...data);
    if (data.length < pageSize) break;
  }
  const pending = applications.filter((application) => application.status === "pending");
  const approved = applications.filter((application) => application.status === "approved");

  function card(application: (typeof applications)[number]) {
    const category = categories.find((item) => item.id === application.category_id);
    return (
      <article key={application.id} className="application-card review-card">
        <h2>{application.business_name}</h2>
        <p>{application.business_description}</p>
        <dl className="review-details">
          <div><dt>Applicant</dt><dd>{application.full_name}</dd></div>
          <div><dt>Email</dt><dd>{application.email}</dd></div>
          <div><dt>Phone</dt><dd>{application.phone}</dd></div>
          {application.website && <div><dt>Website</dt><dd>{application.website}</dd></div>}
          <div><dt>Location</dt><dd>{application.city}, {locations.states.find((item) => item.id === application.state_id)?.name ?? "Unknown state"}</dd></div>
          <div><dt>Category</dt><dd>{category ? categoryName(category) : "Unknown category"}</dd></div>
        </dl>
        {application.status === "pending" ? <ApplicationReviewControls application={application} /> : (
          <>
            <p>Invitation status: <strong>{application.invitation_state.replaceAll("_", " ")}</strong></p>
            <InvitationRetryControls application={application} />
          </>
        )}
      </article>
    );
  }

  return (
    <main className="page-wrap application-page">
      <div className="review-header">
        <h1>Customer applications</h1>
        <form action={signOut}><button>Sign out</button></form>
      </div>
      <p><Link href="/admin/customers">Manage customers</Link> · <a href="/admin/advertising">Manage advertising</a> · <a href="/admin/agreements">Manage agreements</a></p>
      <section><h2>Pending review</h2>{pending.length ? pending.map(card) : <p>No pending applications.</p>}</section>
      <section><h2>Approved applications</h2>{approved.length ? approved.map(card) : <p>No approved applications.</p>}</section>
    </main>
  );
}

export default function ApplicationsPage() {
  return <Suspense fallback={<main className="page-wrap">Loading applications…</main>}><ApplicationsContent /></Suspense>;
}
