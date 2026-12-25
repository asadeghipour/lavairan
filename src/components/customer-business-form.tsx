"use client";

import { useActionState, useState } from "react";
import { categoryName } from "@/lib/categories";
import { saveCustomerBusiness, type BusinessSaveState } from "@/app/customer/businesses/actions";
import type { getCategories, Locations } from "@/lib/supabase/public-data";
import type { Database } from "@/types/database.types";

type Business = Pick<Database["public"]["Tables"]["businesses"]["Row"],
  "id" | "name" | "description" | "website_url" | "phone" | "email" | "street_address" |
  "city_id" | "state_id" | "zip_code" | "logo_url" | "content_status">;

const initialState: BusinessSaveState = { message: "", success: false };

export function CustomerBusinessForm({
  business,
  categoryIds,
  listingTier,
  listingStatus,
  categories,
  locations,
  actionOverride,
}: {
  business?: Business;
  categoryIds: string[];
  listingTier: "free" | "premium" | null;
  listingStatus: "draft" | "published" | "suspended";
  categories: Awaited<ReturnType<typeof getCategories>>;
  locations: Locations;
  actionOverride?: typeof saveCustomerBusiness;
}) {
  const [state, action, pending] = useActionState(actionOverride ?? saveCustomerBusiness, initialState);
  const [stateId, setStateId] = useState(String(business?.state_id ?? ""));
  const [selectedCategoryIds, setSelectedCategoryIds] = useState(categoryIds);
  const cityOptions = locations.cities.filter((city) => String(city.state_id) === stateId);
  const effectiveStatus = listingStatus === "suspended" || business?.content_status === "suspended"
    ? "suspended" : listingStatus;
  const currentCityId = cityOptions.some((city) => city.id === business?.city_id) ? business?.city_id ?? "" : "";

  return (
    <form action={action} className="application-form customer-business-form">
      {business && <input type="hidden" name="businessId" value={business.id} />}
      <label>Business name<input name="name" required maxLength={160} defaultValue={business?.name ?? ""} /></label>
      <label>Business description<textarea name="description" rows={4} maxLength={2000} defaultValue={business?.description ?? ""} /></label>
      <label>Website<input name="website" type="url" maxLength={2048} placeholder="https://example.com" defaultValue={business?.website_url ?? ""} /></label>
      <label>Phone<input name="phone" type="tel" maxLength={30} defaultValue={business?.phone ?? ""} /></label>
      <label>Email<input name="email" type="email" maxLength={254} defaultValue={business?.email ?? ""} /></label>
      <label>Street address<input name="streetAddress" maxLength={200} autoComplete="street-address" defaultValue={business?.street_address ?? ""} /></label>
      <label>State<select name="stateId" required value={stateId} onChange={(event) => setStateId(event.target.value)}>
        <option value="">Select a state</option>
        {locations.states.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
      </select></label>
      <label>City<select name="cityId" value={currentCityId} disabled={!stateId} key={`${stateId}:${business?.city_id ?? ""}`}>
        <option value="">Select a city (optional)</option>
        {cityOptions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
      </select></label>
      <label>ZIP code<input name="zipCode" maxLength={20} autoComplete="postal-code" defaultValue={business?.zip_code ?? ""} /></label>
      <fieldset className="category-checkboxes">
        <legend>Business categories</legend>
        {categories.map((item) => <label key={item.id}>
          <input type="checkbox" name="categoryIds" value={item.id}
            checked={selectedCategoryIds.includes(item.id)}
            onChange={(event) => setSelectedCategoryIds((current) => event.target.checked
              ? [...current, item.id] : current.filter((id) => id !== item.id))} />
          {categoryName(item)}
        </label>)}
      </fieldset>
      {business && <p>{listingTier === "premium" ? "Premium listing entitlement" : "Basic directory listing — free"}</p>}
      <label>Listing visibility<select name="listingStatus" defaultValue={effectiveStatus === "suspended" ? "draft" : effectiveStatus}
        disabled={effectiveStatus === "suspended"}>
        {effectiveStatus === "suspended"
          ? <option value="draft">Suspended by administrator</option>
          : <><option value="draft">Unpublished</option><option value="published">Published</option></>}
      </select></label>
      {effectiveStatus === "suspended" && <input type="hidden" name="listingStatus" value="draft" />}
      <label>Business logo (PNG or JPEG, max 700 KB)
        <input name="logo" type="file" accept="image/png,image/jpeg" />
      </label>
      {business?.logo_url && <p>Current logo is set. Upload a new image to replace it.</p>}
      {state.message && <p className={state.success ? "application-message" : "application-error"}
        role={state.success ? "status" : "alert"}>{state.message}</p>}
      <button type="submit" disabled={pending}>{pending ? "Saving…" : business ? "Save business" : "Create business"}</button>
    </form>
  );
}
