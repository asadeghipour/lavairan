import { AdminLoginForm } from "@/components/admin-login-form";

export default function AdminLoginPage() {
  return (
    <main className="page-wrap application-page">
      <section className="application-card">
        <h1>Administrator sign in</h1>
        <p>Sign in with your administrator credentials and enrolled authenticator.</p>
        <AdminLoginForm />
      </section>
    </main>
  );
}
