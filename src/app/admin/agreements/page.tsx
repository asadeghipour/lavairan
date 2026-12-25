import { Suspense } from "react";
import { io } from "next/cache";
import Link from "next/link";
import { redirect } from "next/navigation";
import { AgreementPublishForm } from "@/components/agreement-publish-form";
import { createClient } from "@/lib/supabase/server";
import type { ActivationDatabase } from "@/lib/supabase/activation-database";

async function AgreementManagement() {
  await io();
  const supabase = await createClient<ActivationDatabase>();
  const { data: claims, error: claimsError } = await supabase.auth.getClaims();
  const { data: admin, error: adminError } = await supabase.rpc("get_current_admin");
  if (claimsError || !claims?.claims.sub || adminError || !admin) redirect("/admin/login");
  const { data: documents, error } = await supabase.rpc("current_agreements");
  if (error) throw new Error("Unable to load current agreements.", { cause: error });
  return (
    <main className="page-wrap application-page">
      <section className="application-card">
        <h1>Agreement management</h1>
        <p><a href="/admin/applications">Applications</a> · <a href="/admin/advertising">Advertising</a> · <Link href="/admin/customers">Customers</Link></p>
        <p>Current versions:</p>
        {documents.length ? <ul>{documents.map((document) => (
          <li key={document.id}><a href={`/agreements/${document.id}`}>{document.kind.replaceAll("_", " ")}: {document.version}</a></li>
        ))}</ul> : <p>No documents have been published.</p>}
        <AgreementPublishForm />
      </section>
    </main>
  );
}

export default function AgreementManagementPage() {
  return <Suspense fallback={<main className="page-wrap">Loading agreements…</main>}><AgreementManagement /></Suspense>;
}
