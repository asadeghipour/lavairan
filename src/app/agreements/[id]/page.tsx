import { Suspense } from "react";
import { io } from "next/cache";
import { notFound } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import type { ActivationDatabase, AgreementKind } from "@/lib/supabase/activation-database";

const labels: Record<AgreementKind, string> = {
  customer_agreement: "Customer Agreement",
  terms_of_service: "Terms of Service",
  privacy_policy: "Privacy Policy",
};

async function AgreementContent({ params }: { params: Promise<{ id: string }> }) {
  await io();
  const { id } = await params;
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) notFound();
  const supabase = await createClient<ActivationDatabase>();
  const { data, error } = await supabase.from("agreement_documents").select("kind, version, body").eq("id", id).maybeSingle();
  if (error) throw new Error("Unable to load agreement.", { cause: error });
  if (!data) notFound();
  return (
    <main className="page-wrap application-page">
      <article className="application-card">
        <h1>{labels[data.kind]}</h1>
        <p>Version: {data.version}</p>
        <div style={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere" }}>{data.body}</div>
      </article>
    </main>
  );
}

export default function AgreementPage({ params }: { params: Promise<{ id: string }> }) {
  return <Suspense fallback={<main className="page-wrap">Loading document…</main>}><AgreementContent params={params} /></Suspense>;
}
