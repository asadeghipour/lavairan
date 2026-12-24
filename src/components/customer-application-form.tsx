"use client";

import { useActionState } from "react";
import { submitApplication } from "@/app/advertise/actions";
import { categoryName } from "@/lib/categories";
import { emptyApplication, type ApplicationState } from "@/lib/customer-application";
import type { getCategories, Locations } from "@/lib/supabase/public-data";

const initialState: ApplicationState = { message: "", success: false, values: emptyApplication };

export function CustomerApplicationForm({ states, categories }: {
  states: Locations["states"];
  categories: Awaited<ReturnType<typeof getCategories>>;
}) {
  const [state, action, pending] = useActionState(submitApplication, initialState);
  if (state.success) return <p className="application-message" role="status">{state.message}</p>;
  const values = state.values;
  return (
    <form action={action} className="application-form">
      <label>Full name<input name="fullName" required maxLength={120} autoComplete="name" defaultValue={values.fullName} /></label>
      <label>Business or organization name<input name="businessName" required maxLength={160} autoComplete="organization" defaultValue={values.businessName} /></label>
      <label>Business description<textarea name="description" required maxLength={500} rows={4} defaultValue={values.description} /><span>Maximum 500 characters.</span></label>
      <label>Email<input name="email" type="email" required maxLength={254} autoComplete="email" defaultValue={values.email} /></label>
      <label>Phone number<input name="phone" type="tel" required maxLength={30} autoComplete="tel" defaultValue={values.phone} /></label>
      <label>Website (optional)<input name="website" type="url" maxLength={2048} placeholder="https://example.com" defaultValue={values.website} /></label>
      <label>State<select name="stateId" required defaultValue={values.stateId}>
        <option value="">Select a state</option>
        {states.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
      </select></label>
      <label>City<input name="city" required maxLength={100} autoComplete="address-level2" defaultValue={values.city} /></label>
      <label>Business category<select name="categoryId" required defaultValue={values.categoryId}>
        <option value="">Select a category</option>
        {categories.map((item) => <option key={item.id} value={item.id}>{categoryName(item)}</option>)}
      </select></label>
      {state.message && <p className="application-error" role="alert">{state.message}</p>}
      <button type="submit" disabled={pending}>{pending ? "Submitting…" : "Submit application"}</button>
    </form>
  );
}
