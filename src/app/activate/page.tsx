import { CustomerActivation } from "@/components/customer-activation";

export default function ActivatePage() {
  return (
    <main className="page-wrap application-page">
      <section className="application-card">
        <h1>Account activation</h1>
        <CustomerActivation />
      </section>
    </main>
  );
}
