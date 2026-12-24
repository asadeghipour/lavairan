"use client";

import { useActionState } from "react";
import { publishAgreement } from "@/app/admin/agreements/actions";

export function AgreementPublishForm() {
  const [state, action, pending] = useActionState(publishAgreement, { message: "", success: false });
  return (
    <form className="application-form" action={action}>
      <label>Document
        <select name="kind" required>
          <option value="customer_agreement">Customer Agreement</option>
          <option value="terms_of_service">Terms of Service</option>
          <option value="privacy_policy">Privacy Policy</option>
        </select>
      </label>
      <label>Version<input name="version" maxLength={100} required /></label>
      <label>Approved document text<textarea name="body" maxLength={100000} rows={16} required /></label>
      <p>Publish only approved text. Published versions cannot be edited.</p>
      {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
      <button disabled={pending}>{pending ? "Publishing…" : "Publish version"}</button>
    </form>
  );
}
