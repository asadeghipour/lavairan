import { HeritageBanner } from "@/components/heritage-banner";
import { CustomerAuth } from "@/components/customer-auth";

export default function CustomerLoginPage() {
  return (
    <main className="page-wrap application-page">
      <HeritageBanner compact />
      <section className="application-card">
        <h1>Customer sign in</h1>
        <CustomerAuth mode="login" />
        <p><a href="/customer/recover">Forgot your password?</a></p>
      </section>
    </main>
  );
}
