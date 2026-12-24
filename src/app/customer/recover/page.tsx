import { HeritageBanner } from "@/components/heritage-banner";
import { CustomerAuth } from "@/components/customer-auth";

export default function CustomerRecoveryPage() {
  return (
    <main className="page-wrap application-page">
      <HeritageBanner compact />
      <section className="application-card">
        <h1>Recover your password</h1>
        <CustomerAuth mode="recover" />
        <p><a href="/customer/login">Back to customer sign in</a></p>
      </section>
    </main>
  );
}
