"use client";

import { useActionState } from "react";
import { retryInvitation, reviewApplication, type ReviewState } from "@/app/admin/applications/actions";
import type { AdminDatabase } from "@/lib/supabase/admin-database";

type Application = AdminDatabase["public"]["Tables"]["customer_applications"]["Row"];
const initial: ReviewState = { message: "", success: false };

export function ApplicationReviewControls({ application }: { application: Application }) {
  const [state, action, pending] = useActionState(reviewApplication, initial);
  return (
    <form action={action} className="application-form">
      <input type="hidden" name="applicationId" value={application.id} />
      <label>Reason for approval or rejection<textarea name="reason" maxLength={500} required rows={2} /></label>
      {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
      <div className="review-buttons">
        <button name="decision" value="approved" disabled={pending}>Approve and invite</button>
        <button name="decision" value="rejected" disabled={pending} className="review-reject">Reject</button>
      </div>
    </form>
  );
}

export function InvitationRetryControls({ application }: { application: Application }) {
  const [state, action, pending] = useActionState(retryInvitation, initial);
  if (application.invitation_state === "sent") return null;
  if (application.invitation_state === "sending" || application.invitation_state === "uncertain") {
    return <p className="application-error">Delivery may be in progress or uncertain. Automatic retry is disabled; operator investigation is required.</p>;
  }
  return (
    <form action={action} className="application-form">
      <input type="hidden" name="applicationId" value={application.id} />
      {state.message && <p className={state.success ? "application-message" : "application-error"} role="status">{state.message}</p>}
      <button disabled={pending}>{pending ? "Sending…" : "Send invitation"}</button>
    </form>
  );
}
