import { Suspense } from "react";
import { CustomerApplicationForm } from "@/components/customer-application-form";
import { HeritageBanner } from "@/components/heritage-banner";
import { getCategories, getLocations } from "@/lib/supabase/public-data";

async function AdvertiseContent() {
  const [locations, categories] = await Promise.all([getLocations(), getCategories()]);
  return (
    <main className="page-wrap application-page">
      <HeritageBanner compact />
      <section className="application-card">
        <h1>Advertise With Us</h1>
        <p>Submit an application for review. An account is not created by this form.</p>
        <p>Already have an active customer account? <a href="/customer/login">Customer sign in</a></p>
        <CustomerApplicationForm states={locations.states} categories={categories} />
      </section>
    </main>
  );
}

export default function AdvertisePage() {
  return <Suspense fallback={<main className="page-wrap">Loading application…</main>}><AdvertiseContent /></Suspense>;
}
