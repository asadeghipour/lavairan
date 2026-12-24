"use client";

import { useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";
import type { ActivationDatabase, AgreementKind, CurrentAgreement } from "@/lib/supabase/activation-database";

const labels: Record<AgreementKind, string> = {
  customer_agreement: "Customer Agreement",
  terms_of_service: "Terms of Service",
  privacy_policy: "Privacy Policy",
};
const kinds: AgreementKind[] = ["customer_agreement", "terms_of_service", "privacy_policy"];

export function CustomerActivation() {
  const [agreements, setAgreements] = useState<CurrentAgreement[]>([]);
  const [state, setState] = useState<"loading" | "sign-in" | "ineligible" | "ready" | "complete">("loading");
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");

  async function load() {
    const supabase = createClient<ActivationDatabase>();
    const { data: user, error: userError } = await supabase.auth.getUser();
    if (userError || !user.user) {
      if (userError && userError.name !== "AuthSessionMissingError") {
        console.error("Unable to verify activation session:", userError.name);
        setMessage("Unable to verify your session. Please try again.");
      }
      setState("sign-in");
      return;
    }
    const [eligibility, documents] = await Promise.all([
      supabase.rpc("invited_customer_eligible"),
      supabase.rpc("current_agreements"),
    ]);
    if (eligibility.error || documents.error) {
      console.error("Unable to load activation:", eligibility.error?.code, documents.error?.code);
      setMessage("Unable to verify activation eligibility. Please try again.");
      setState("sign-in");
      return;
    }
    setAgreements(documents.data);
    setState(eligibility.data ? "ready" : "ineligible");
  }

  useEffect(() => {
    const fragment = new URLSearchParams(window.location.hash.slice(1));
    const accessToken = fragment.get("access_token");
    const refreshToken = fragment.get("refresh_token");
    const redirectType = fragment.get("type");
    if (accessToken || refreshToken || fragment.has("error")) {
      window.history.replaceState(window.history.state, "", `${window.location.pathname}${window.location.search}`);
    }
    void Promise.resolve().then(async () => {
      const supabase = createClient<ActivationDatabase>();
      if (accessToken || refreshToken) {
        if (!accessToken || !refreshToken || !["invite", "recovery"].includes(redirectType ?? "")) {
          setMessage("The activation link is invalid. Request a recovery link.");
          setState("sign-in");
          return;
        }
        const { error } = await supabase.auth.setSession({ access_token: accessToken, refresh_token: refreshToken });
        if (error) {
          setMessage("The activation link is invalid or expired. Request a recovery link.");
          setState("sign-in");
          return;
        }
      } else if (fragment.has("error")) {
        setMessage("The activation link is invalid or expired. Request a recovery link.");
      }
      await load();
    });
  }, []);

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const email = form.get("email");
    const password = form.get("password");
    if (typeof email !== "string" || typeof password !== "string") return;
    setPending(true);
    setMessage("");
    const { error } = await createClient<ActivationDatabase>().auth.signInWithPassword({ email: email.trim(), password });
    if (error) setMessage("Unable to sign in. Request a recovery link if needed.");
    else await load();
    setPending(false);
  }

  async function recover(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const email = new FormData(event.currentTarget).get("recoveryEmail");
    if (typeof email !== "string" || !email.trim()) return;
    setPending(true);
    setMessage("");
    const { error } = await createClient<ActivationDatabase>().auth.resetPasswordForEmail(email.trim(), {
      redirectTo: `${window.location.origin}/activate`,
    });
    setMessage(error
      ? "Unable to request a recovery email. Please try again later."
      : "If the email is eligible, a recovery link will be sent. Open it in this browser.");
    setPending(false);
  }

  async function activate(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const password = form.get("password");
    const confirm = form.get("confirmPassword");
    const ids = Object.fromEntries(agreements.map((item) => [item.kind, item.id]));
    if (typeof password !== "string" || password.length < 8 || password !== confirm ||
        form.get("agreed") !== "on" || !kinds.every((kind) => ids[kind])) {
      setMessage("Confirm a password of at least eight characters and accept all three documents.");
      return;
    }
    setPending(true);
    setMessage("");
    const supabase = createClient<ActivationDatabase>();
    const result = await supabase.auth.updateUser({ password });
    if (result.error) {
      if (result.error.code !== "same_password") {
        setMessage("Unable to set the password. Check the password requirements and try again.");
        setPending(false);
        return;
      }
      const { data: current, error: userError } = await supabase.auth.getUser();
      if (userError || !current.user?.email) {
        setMessage("Unable to verify your existing password. Please try again.");
        setPending(false);
        return;
      }
      const verification = await supabase.auth.signInWithPassword({ email: current.user.email, password });
      if (verification.error) {
        setMessage("Unable to verify your existing password. Please try again.");
        setPending(false);
        return;
      }
    }
    const activation = await supabase.rpc("activate_invited_customer", {
      p_agreed: true,
      p_customer_agreement: ids.customer_agreement,
      p_terms_of_service: ids.terms_of_service,
      p_privacy_policy: ids.privacy_policy,
    });
    if (activation.error) {
      console.error("Customer activation failed:", activation.error.code);
      setMessage(activation.error.code === "P1011"
        ? "The documents changed. Review the current versions and accept them again."
        : "Unable to confirm activation. Refresh the page or contact support.");
      await load();
    } else {
      setState("complete");
    }
    setPending(false);
  }

  if (state === "loading") return <p>Checking your invitation…</p>;
  if (state === "complete") return <p>Your customer account is active.</p>;
  if (state === "ineligible") return <p>This session is not eligible for customer activation. Contact support if you need help.</p>;
  if (state === "sign-in") return (
    <>
      <p>Open your invitation link, sign in with a previously created password, or request a recovery link.</p>
      <form className="application-form" onSubmit={signIn}>
        <label>Email<input name="email" type="email" autoComplete="email" required /></label>
        <label>Password<input name="password" type="password" autoComplete="current-password" required /></label>
        <button disabled={pending}>Sign in</button>
      </form>
      <form className="application-form" onSubmit={recover}>
        <label>Email for recovery<input name="recoveryEmail" type="email" autoComplete="email" required /></label>
        <button disabled={pending}>Send recovery link</button>
      </form>
      {message && <p className="application-error" role="status">{message}</p>}
    </>
  );
  const ready = kinds.every((kind) => agreements.some((item) => item.kind === kind));
  return (
    <>
      {!ready ? <p>Activation is unavailable until all required documents are published.</p> : (
        <form key={agreements.map((item) => item.id).join(":")} className="application-form" onSubmit={activate}>
          <label>New password<input name="password" type="password" autoComplete="new-password" minLength={8} required /></label>
          <label>Confirm password<input name="confirmPassword" type="password" autoComplete="new-password" minLength={8} required /></label>
          <label className="review-confirm">
            <input name="agreed" type="checkbox" required />
            <span>I have read and agree to the{" "}
              <a href={`/agreements/${agreements.find((item) => item.kind === "customer_agreement")?.id}`} target="_blank" rel="noopener noreferrer">Customer Agreement</a>{" "}
              and{" "}
              <a href={`/agreements/${agreements.find((item) => item.kind === "terms_of_service")?.id}`} target="_blank" rel="noopener noreferrer">Terms of Service</a>,
              {" "}and acknowledge the{" "}
              <a href={`/agreements/${agreements.find((item) => item.kind === "privacy_policy")?.id}`} target="_blank" rel="noopener noreferrer">Privacy Policy</a>.
            </span>
          </label>
          {agreements.map((item) => <p key={item.id}>{labels[item.kind]}: {item.version}</p>)}
          <button disabled={pending}>{pending ? "Activating…" : "Activate account"}</button>
        </form>
      )}
      {message && <p className="application-error" role="alert">{message}</p>}
    </>
  );
}
