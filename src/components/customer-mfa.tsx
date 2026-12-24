"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

type Factor = { id: string; factor_type: string; friendly_name?: string };

export function CustomerMfa({ factors }: { factors: Factor[] }) {
  const router = useRouter();
  const [setup, setSetup] = useState<{ id: string; secret: string } | null>(null);
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");
  const [confirmRemoval, setConfirmRemoval] = useState<string | null>(null);

  async function enroll() {
    setPending(true);
    setMessage("");
    const result = await createClient().auth.mfa.enroll({ factorType: "totp" });
    if (result.error) {
      setMessage("Unable to start authenticator setup. Please try again.");
    } else {
      setSetup({ id: result.data.id, secret: result.data.totp.secret });
    }
    setPending(false);
  }

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const code = String(new FormData(event.currentTarget).get("code") ?? "");
    if (!setup || !/^[0-9]{6}$/.test(code)) {
      setMessage("Enter the six-digit authenticator code.");
      return;
    }
    setPending(true);
    setMessage("");
    const { error } = await createClient().auth.mfa.challengeAndVerify({ factorId: setup.id, code });
    if (error) {
      setMessage("Authenticator verification failed. Please try again.");
    } else {
      setSetup(null);
      setMessage("Authenticator enabled.");
      router.refresh();
    }
    setPending(false);
  }

  async function remove(factorId: string) {
    setPending(true);
    setMessage("");
    const { error } = await createClient().auth.mfa.unenroll({ factorId });
    if (error) {
      setMessage("Unable to remove the authenticator. Sign in again and verify your security factor.");
    } else {
      setSetup(null);
      setConfirmRemoval(null);
      setMessage("Authenticator removed.");
      router.refresh();
    }
    setPending(false);
  }

  return (
    <div>
      {factors.map((factor) => <div key={factor.id}>
        <p>{factor.friendly_name || "Security factor"} ({factor.factor_type})</p>
        {factor.factor_type === "totp" && (confirmRemoval === factor.id ? <>
          <p>Removing this authenticator disables that additional sign-in check.</p>
          <button type="button" disabled={pending} onClick={() => remove(factor.id)}>Confirm removal</button>
          <button type="button" disabled={pending} onClick={() => setConfirmRemoval(null)}>Keep authenticator</button>
        </> : <button type="button" disabled={pending} onClick={() => setConfirmRemoval(factor.id)}>Remove authenticator</button>)}
      </div>)}
      {!setup && !factors.length && <button type="button" disabled={pending} onClick={enroll}>Set up an authenticator</button>}
      {setup && <>
        <p>Add this setup key to your authenticator app. Keep it private.</p>
        <p><code>{setup.secret}</code></p>
        <form method="post" className="application-form" onSubmit={verify}>
          <label>Authenticator code<input name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={6} required /></label>
          <button disabled={pending}>{pending ? "Verifying…" : "Enable authenticator"}</button>
        </form>
        <button type="button" disabled={pending} onClick={() => remove(setup.id)}>Cancel setup</button>
      </>}
      {message && <p role="status">{message}</p>}
    </div>
  );
}
