"use client";

import { useActionState } from "react";
import {
  administerCustomerLifecycle,
  type CustomerLifecycleActionState,
} from "@/app/admin/customers/actions";

type PositionOption = {
  id: number;
  page: string;
  position_type: string;
  position_number: number;
  ad_size: string | null;
  coverage: string;
  strategy: string;
};

type LifecycleFormProps =
  | { mode: "account-suspend" | "account-reactivate"; customerId: string }
  | {
      mode: "content-suspend" | "content-reactivate";
      customerId: string;
      resourceType: "business" | "business_listing" | "event" | "advertisement";
      resourceId: string;
    }
  | {
      mode: "complimentary-grant";
      customerId: string;
      adId: string;
      positions: PositionOption[];
    }
  | {
      mode: "payment-flag";
      customerId: string;
      paymentAttemptId: string;
      flagType: "uncertain" | "late" | "disputed";
    }
  | { mode: "payment-resolve"; customerId: string; flagId: string };

const initialState: CustomerLifecycleActionState = { success: false, message: "" };

function submitLabel(mode: LifecycleFormProps["mode"], flagType?: string): string {
  if (mode === "account-suspend") return "Suspend customer";
  if (mode === "account-reactivate") return "Reactivate customer";
  if (mode === "content-suspend") return "Suspend";
  if (mode === "content-reactivate") return "Reactivate";
  if (mode === "complimentary-grant") return "Grant complimentary placement";
  if (mode === "payment-resolve") return "Resolve reconciliation flag";
  return `Flag ${flagType ?? "payment"}`;
}

export function CustomerLifecycleForm(props: LifecycleFormProps) {
  const [state, action, pending] = useActionState(administerCustomerLifecycle, initialState);
  return (
    <form action={action} className="application-form">
      <input type="hidden" name="mode" value={props.mode} />
      <input type="hidden" name="customerId" value={props.customerId} />
      {props.mode === "content-suspend" || props.mode === "content-reactivate" ? (
        <>
          <input type="hidden" name="resourceType" value={props.resourceType} />
          <input type="hidden" name="resourceId" value={props.resourceId} />
        </>
      ) : null}
      {props.mode === "complimentary-grant" ? (
        <>
          <input type="hidden" name="adId" value={props.adId} />
          <label>
            Configured position
            <select name="positionId" required defaultValue="">
              <option value="" disabled>Select an eligible position</option>
              {props.positions.map((position) => (
                <option key={position.id} value={position.id}>
                  {position.page} / {position.position_type} #{position.position_number} / {position.ad_size} / {position.coverage} / {position.strategy}
                </option>
              ))}
            </select>
          </label>
          <div className="form-grid">
            <label>
              Starts (UTC)
              <input name="startsAtUtc" type="datetime-local" required />
            </label>
            <label>
              Expires (UTC)
              <input name="expiresAtUtc" type="datetime-local" required />
            </label>
          </div>
          <p>This grant creates no charge and never renews automatically. Any existing automatic renewal for this advertisement is disabled; already-paid time remains recorded.</p>
        </>
      ) : null}
      {props.mode === "payment-flag" ? (
        <>
          <input type="hidden" name="paymentAttemptId" value={props.paymentAttemptId} />
          <input type="hidden" name="flagType" value={props.flagType} />
          <p>Flag type: {props.flagType}</p>
        </>
      ) : null}
      {props.mode === "payment-resolve" ? (
        <input type="hidden" name="flagId" value={props.flagId} />
      ) : null}
      {props.mode === "account-suspend" ? (
        <label className="checkbox-label">
          <input name="seriousViolation" type="checkbox" />
          Serious violation: release eligible fixed reservations immediately
        </label>
      ) : null}
      <label>
        {props.mode === "payment-resolve" ? "Resolution note" : "Reason"}
        <textarea name="reason" rows={2} maxLength={500} required />
      </label>
      {state.message ? (
        <p className={state.success ? "application-message" : "application-error"}
          role={state.success ? "status" : "alert"}>{state.message}</p>
      ) : null}
      <button type="submit" disabled={pending ||
        (props.mode === "complimentary-grant" && props.positions.length === 0)}>
        {pending ? "Saving…" : submitLabel(props.mode, props.mode === "payment-flag" ? props.flagType : undefined)}
      </button>
    </form>
  );
}
