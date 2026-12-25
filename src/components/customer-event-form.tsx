"use client";

import { useActionState, useState } from "react";
import { saveCustomerEvent, type EventSaveState } from "@/app/customer/events/actions";
import type { Locations } from "@/lib/supabase/public-data";
import type { Database } from "@/types/database.types";

type CustomerEvent = Database["public"]["Tables"]["events"]["Row"];

const initialState: EventSaveState = { message: "", success: false };

export function CustomerEventForm({ event, locations, actionOverride }: {
  event?: CustomerEvent;
  locations: Locations;
  actionOverride?: typeof saveCustomerEvent;
}) {
  const initialStateId = event?.state_id ?? locations.cities.find((city) => city.id === event?.city_id)?.state_id ?? "";
  const [stateId, setStateId] = useState(String(initialStateId));
  const [state, action, pending] = useActionState(actionOverride ?? saveCustomerEvent, initialState);
  const cityOptions = locations.cities.filter((city) => String(city.state_id) === stateId);
  const cityId = cityOptions.some((city) => city.id === event?.city_id) ? event?.city_id ?? "" : "";
  const suspended = event?.content_status === "suspended";

  return (
    <form action={action} className="application-form customer-event-form">
      {event && <input type="hidden" name="eventId" value={event.id} />}
      <label>Event title<input name="title" required maxLength={160} defaultValue={event?.title ?? ""} /></label>
      <label>Event description<textarea name="description" rows={5} maxLength={5000} defaultValue={event?.description ?? ""} /></label>
      <label>Venue<input name="venueName" maxLength={160} defaultValue={event?.venue_name ?? ""} /></label>
      <label>Street address<input name="streetAddress" maxLength={240} autoComplete="street-address"
        defaultValue={event?.street_address ?? ""} /></label>
      <label>State<select name="stateId" required value={stateId}
        onChange={(change) => setStateId(change.target.value)}>
        <option value="">Select a state</option>
        {locations.states.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
      </select></label>
      <label>City<select name="cityId" required defaultValue={cityId} disabled={!stateId}
        key={`${stateId}:${event?.city_id ?? ""}`}>
        <option value="">Select a city</option>
        {cityOptions.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
      </select></label>
      <label>ZIP code<input name="zipCode" maxLength={20} autoComplete="postal-code"
        defaultValue={event?.zip_code ?? ""} /></label>
      <div className="event-schedule">
        <label>Start date<input name="startDate" type="date" required
          defaultValue={event?.start_date ?? ""} /></label>
        <label>Start time<input name="startTime" type="time" required step={60}
          defaultValue={event?.start_time?.slice(0, 5) ?? ""} /></label>
        <label>End date<input name="endDate" type="date" required
          defaultValue={event?.end_date ?? event?.start_date ?? ""} /></label>
        <label>End time<input name="endTime" type="time" required step={60}
          defaultValue={event?.end_time?.slice(0, 5) ?? ""} /></label>
      </div>
      <label>Event time zone<input name="eventTimezone" list="customer-event-time-zones" required maxLength={100}
        defaultValue={event?.event_timezone ?? "America/New_York"} placeholder="America/New_York" /></label>
      <label>Ticket purchase link (optional)<input name="ticketUrl" type="url" maxLength={2048}
        placeholder="https://tickets.example.com/event" defaultValue={event?.ticket_url ?? ""} /></label>
      <label className="event-sold-out">
        <input name="soldOut" type="checkbox" defaultChecked={event?.sold_out ?? false} />
        Mark this event as Sold Out
      </label>
      <label>Event image (PNG or JPEG, max 700 KB)
        <input name="eventImage" type="file" accept="image/png,image/jpeg" />
      </label>
      {event?.image_url && <p>A current event image is set. Upload a new image to replace it.</p>}
      <label>Event visibility<select name="status" defaultValue={suspended ? "draft" : event?.content_status ?? "draft"}
        disabled={suspended}>
        {suspended
          ? <option value="draft">Suspended by administrator</option>
          : <><option value="draft">Unpublished</option><option value="published">Published</option></>}
      </select></label>
      {suspended && <input type="hidden" name="status" value="draft" />}
      <p className="event-publishing-note">Published events appear without additional administrator approval.</p>
      {state.message && <p className={state.success ? "application-message" : "application-error"}
        role={state.success ? "status" : "alert"}>{state.message}</p>}
      <button type="submit" disabled={pending}>{pending ? "Saving…" : event ? "Save event" : "Create event"}</button>
    </form>
  );
}
