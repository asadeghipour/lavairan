"use client";

import { useActionState } from "react";
import {
  endCustomerSupport,
  startCustomerSupport,
  type CustomerSupportActionState,
} from "@/app/admin/customers/actions";
import type { CustomerSupportSession } from "@/lib/admin-customer-support";

const initialState: CustomerSupportActionState = { success: false, message: "" };

export function ManageAsCustomerForm({ customerId }: { customerId: string }) {
  const [state, action, pending] = useActionState(startCustomerSupport, initialState);
  return (
    <form action={action} className="application-form">
      <input type="hidden" name="customerId" value={customerId} />
      <label>
        Support reason
        <textarea name="reason" rows={3} maxLength={500} required
          placeholder="Describe the customer's request and the support work to be performed." />
      </label>
      <p>Support mode keeps your administrator account and MFA session active. Each change is audited under your identity.</p>
      {state.message && <p className={state.success ? "application-message" : "application-error"}
        role={state.success ? "status" : "alert"}>{state.message}</p>}
      <button type="submit" disabled={pending}>{pending ? "Starting…" : "Manage as Customer"}</button>
    </form>
  );
}

export function CustomerSupportModeBanner({ session }: { session: CustomerSupportSession }) {
  return (
    <aside className="admin-customer-support-banner" role="status" aria-label="Administrator support mode">
      <div>
        <strong>SUPPORT MODE — changes are made as an administrator</strong>
        <p>
          Managing {session.customer_full_name || session.customer_email} ({session.customer_email}).
          {" "}Administrator: {session.admin_full_name || session.admin_user_id}.
        </p>
        <p>Reason: {session.reason}</p>
        {!session.can_manage && <p>This customer account is no longer active; support mode is read-only.</p>}
      </div>
      <form action={endCustomerSupport}>
        <button type="submit">Exit support mode</button>
      </form>
    </aside>
  );
}
