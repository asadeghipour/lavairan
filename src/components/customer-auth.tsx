"use client";

import { useEffect, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import type { CustomerDatabase } from "@/lib/supabase/customer-database";

type Factor = { id: string; friendly_name?: string };
type Step = "login" | "request" | "checking" | "verify" | "reset" | "complete";

export function CustomerAuth({ mode }: { mode: "login" | "recover" }) {
  const router = useRouter();
  const [step, setStep] = useState<Step>(mode === "login" ? "login" : "request");
  const [factors, setFactors] = useState<Factor[]>([]);
  const [factorId, setFactorId] = useState("");
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);

  async function checkCustomer() {
    const supabase = createClient<CustomerDatabase>();
    const { data, error } = await supabase.auth.getUser();
    if (error) {
      console.error("Unable to verify customer session:", error.name);
      return null;
    }
    if (!data.user) return false;
    const [profile, ready] = await Promise.all([
      supabase.from("profiles").select("role, account_status, deletion_state").eq("id", data.user.id).maybeSingle(),
      supabase.rpc("customer_session_ready"),
    ]);
    if (profile.error) console.error("Unable to verify customer account:", profile.error.code);
    if (ready.error) console.error("Unable to verify customer security policy:", ready.error.code);
    if (ready.error || profile.error) return null;
    return ready.data === true && profile.data?.role === "customer" &&
      profile.data.account_status === "active" && profile.data.deletion_state !== "completed";
  }

  async function finishAuthentication() {
    const customer = await checkCustomer();
    if (!customer) {
      const { error } = await createClient().auth.signOut();
      if (error) console.error("Unable to clear rejected session:", error.name);
      setMessage(customer === null ? "Unable to verify your account. Please try again later."
        : "An active customer account is required.");
      setStep(mode === "login" ? "login" : "request");
      setPending(false);
      return;
    }
    if (mode === "recover") {
      setStep("reset");
      setPending(false);
    } else {
      router.replace("/customer");
      router.refresh();
    }
  }

  async function prepareAuthentication() {
    const supabase = createClient();
    const [user, assurance, enrolled] = await Promise.all([
      supabase.auth.getUser(), supabase.auth.mfa.getAuthenticatorAssuranceLevel(), supabase.auth.mfa.listFactors(),
    ]);
    if (user.error || !user.data.user || assurance.error || enrolled.error) {
      setMessage("Unable to verify your security settings. Please try again.");
      setStep(mode === "login" ? "login" : "request");
      setPending(false);
      return;
    }
    const verified = user.data.user.factors?.some((factor) => factor.status === "verified") ?? false;
    if (verified && assurance.data.currentLevel !== "aal2") {
      if (!enrolled.data.totp.length) {
        setMessage("Your enrolled security factor is not supported here. Contact support.");
        setStep(mode === "login" ? "login" : "request");
      } else {
        setFactors(enrolled.data.totp);
        setFactorId(enrolled.data.totp[0].id);
        setStep("verify");
      }
      setPending(false);
      return;
    }
    await finishAuthentication();
  }

  useEffect(() => {
    if (mode !== "recover") return;
    const fragment = new URLSearchParams(window.location.hash.slice(1));
    const query = new URLSearchParams(window.location.search);
    if (fragment.has("error") || query.has("error")) {
      window.history.replaceState(window.history.state, "", window.location.pathname);
      setTimeout(() => setMessage("The recovery link is invalid or expired. Request a new link."), 0);
    }
    const supabase = createClient();
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event) => {
      if (event === "PASSWORD_RECOVERY") {
        setStep("checking");
        setPending(true);
        // Supabase auth callbacks must not await another auth call.
        setTimeout(() => { void prepareAuthentication(); }, 0);
      }
    });
    return () => subscription.unsubscribe();
    // The recovery event is handled only by the mounted recovery page.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mode]);

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    setMessage("");
    const form = new FormData(event.currentTarget);
    const email = String(form.get("email") ?? "").trim();
    const password = String(form.get("password") ?? "");
    const { error } = await createClient().auth.signInWithPassword({ email, password });
    if (error) {
      setMessage("Unable to sign in with those credentials.");
      setPending(false);
      return;
    }
    await prepareAuthentication();
  }

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const code = String(new FormData(event.currentTarget).get("code") ?? "");
    if (!factorId || !/^[0-9]{6}$/.test(code)) {
      setMessage("Enter the six-digit authenticator code.");
      return;
    }
    setPending(true);
    setMessage("");
    const { error } = await createClient().auth.mfa.challengeAndVerify({ factorId, code });
    if (error) {
      setMessage("Authenticator verification failed. Please try again.");
      setPending(false);
      return;
    }
    await finishAuthentication();
  }

  async function requestRecovery(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    const email = String(new FormData(event.currentTarget).get("email") ?? "").trim();
    const { error } = await createClient().auth.resetPasswordForEmail(email, {
      redirectTo: `${window.location.origin}/customer/recover`,
    });
    setMessage(error ? "Unable to request a recovery email. Please try again later."
      : "If the email is eligible, a recovery link will be sent. Open it in this browser.");
    setPending(false);
  }

  async function resetPassword(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const password = String(form.get("password") ?? "");
    if (password.length < 8 || password !== form.get("confirmPassword")) {
      setMessage("Confirm a password of at least eight characters.");
      return;
    }
    setPending(true);
    setMessage("");
    const customer = await checkCustomer();
    if (!customer) {
      setMessage(customer === null ? "Unable to verify your account. Please try again later."
        : "An active customer account is required.");
      setPending(false);
      return;
    }
    const supabase = createClient();
    const { error } = await supabase.auth.updateUser({ password });
    if (error) {
      setMessage("Unable to update your password. Check the password requirements and try again.");
      setPending(false);
      return;
    }
    const signOut = await supabase.auth.signOut();
    if (signOut.error) {
      setMessage("Password updated, but sign out failed. Please sign out before continuing.");
      setPending(false);
      return;
    }
    setStep("complete");
    setPending(false);
  }

  return (
    <>
      {step === "login" && <form method="post" className="application-form" onSubmit={signIn}>
        <label>Email<input name="email" type="email" autoComplete="username" required /></label>
        <label>Password<input name="password" type="password" autoComplete="current-password" required /></label>
        <button disabled={pending}>{pending ? "Signing in…" : "Sign in"}</button>
      </form>}
      {step === "request" && <form method="post" className="application-form" onSubmit={requestRecovery}>
        <label>Email<input name="email" type="email" autoComplete="email" required /></label>
        <button disabled={pending}>{pending ? "Sending…" : "Send recovery link"}</button>
      </form>}
      {step === "checking" && <p>Checking your recovery link…</p>}
      {step === "verify" && <form method="post" className="application-form" onSubmit={verify}>
        {factors.length > 1 && <label>Authenticator<select value={factorId} onChange={(event) => setFactorId(event.target.value)}>
          {factors.map((factor, index) => <option key={factor.id} value={factor.id}>{factor.friendly_name || `Authenticator ${index + 1}`}</option>)}
        </select></label>}
        <label>Authenticator code<input name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={6} required /></label>
        <button disabled={pending}>{pending ? "Verifying…" : "Verify"}</button>
      </form>}
      {step === "reset" && <form method="post" className="application-form" onSubmit={resetPassword}>
        <label>New password<input name="password" type="password" autoComplete="new-password" minLength={8} required /></label>
        <label>Confirm password<input name="confirmPassword" type="password" autoComplete="new-password" minLength={8} required /></label>
        <button disabled={pending}>{pending ? "Updating…" : "Update password"}</button>
      </form>}
      {step === "complete" && <p>Password updated. You can now sign in.</p>}
      {message && <p className="application-error" role="status">{message}</p>}
    </>
  );
}
