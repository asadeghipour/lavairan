"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

type TotpFactor = { id: string; friendly_name?: string };

export function AdminLoginForm() {
  const router = useRouter();
  const [factors, setFactors] = useState<TotpFactor[]>([]);
  const [factorId, setFactorId] = useState("");
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    setMessage("");
    const form = new FormData(event.currentTarget);
    const email = form.get("email");
    const password = form.get("password");
    if (typeof email !== "string" || typeof password !== "string") {
      setMessage("Enter your email and password.");
      setPending(false);
      return;
    }
    const supabase = createClient();
    const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
    if (error || !data.user) {
      setMessage("Unable to sign in with those credentials.");
      setPending(false);
      return;
    }
    const profile = await supabase.from("profiles").select("role, account_status, deletion_state")
      .eq("id", data.user.id).maybeSingle();
    if (profile.error || profile.data?.role !== "administrator" || profile.data.account_status !== "active" ||
        profile.data.deletion_state === "completed") {
      const { error: signOutError } = await supabase.auth.signOut();
      if (signOutError) console.error("Unable to clear non-administrator session:", signOutError.name);
      setMessage("An active administrator account is required.");
      setPending(false);
      return;
    }
    const result = await supabase.auth.mfa.listFactors();
    if (result.error || !result.data.totp.length) {
      const { error: signOutError } = await supabase.auth.signOut();
      if (signOutError) console.error("Unable to clear session without MFA:", signOutError.name);
      setMessage("A previously enrolled authenticator factor is required.");
      setPending(false);
      return;
    }
    setFactors(result.data.totp);
    setFactorId(result.data.totp[0].id);
    setPending(false);
  }

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    setMessage("");
    const code = new FormData(event.currentTarget).get("code");
    if (typeof code !== "string" || !/^[0-9]{6}$/.test(code) || !factorId) {
      setMessage("Enter the six-digit authenticator code.");
      setPending(false);
      return;
    }
    const supabase = createClient();
    const result = await supabase.auth.mfa.challengeAndVerify({ factorId, code });
    if (result.error) {
      setMessage("Authenticator verification failed. Please try again.");
      setPending(false);
      return;
    }
    const admin = await supabase.rpc("get_current_admin");
    if (admin.error || !admin.data) {
      setMessage("Administrator access could not be verified.");
      setPending(false);
      return;
    }
    router.replace("/admin/applications");
    router.refresh();
  }

  return factors.length ? (
    <form key="verify" className="application-form" onSubmit={verify}>
      {factors.length > 1 && <label>Authenticator
        <select value={factorId} onChange={(event) => setFactorId(event.target.value)}>
          {factors.map((factor, index) => <option value={factor.id} key={factor.id}>{factor.friendly_name || `Authenticator ${index + 1}`}</option>)}
        </select>
      </label>}
      <label>Authenticator code<input name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={6} required /></label>
      {message && <p className="application-error" role="alert">{message}</p>}
      <button disabled={pending}>{pending ? "Verifying…" : "Verify and sign in"}</button>
    </form>
  ) : (
    <form key="sign-in" className="application-form" onSubmit={signIn}>
      <label>Email<input name="email" type="email" autoComplete="username" required /></label>
      <label>Password<input name="password" type="password" autoComplete="current-password" required /></label>
      {message && <p className="application-error" role="alert">{message}</p>}
      <button disabled={pending}>{pending ? "Signing in…" : "Continue"}</button>
    </form>
  );
}
