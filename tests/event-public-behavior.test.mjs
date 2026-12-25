import assert from "node:assert/strict";
import { test } from "node:test";
import { eventIsUpcoming, eventSoldOut, eventTicketUrl } from "../src/lib/events.ts";
import { safeWebUrl } from "../src/lib/safe-web-url.ts";

test("event expiration hides an event at its configured end instant", () => {
  const event = { ends_at: "2026-08-10T18:00:00.000Z" };
  assert.equal(eventIsUpcoming(event, new Date("2026-08-10T17:59:59.999Z")), true);
  assert.equal(eventIsUpcoming(event, new Date("2026-08-10T18:00:00.000Z")), false);
});

test("legacy event expiration uses local end-of-day in the event time zone", () => {
  const event = {
    start_date: "2026-01-15",
    end_date: "2026-01-15",
    event_timezone: "America/New_York",
  };
  assert.equal(eventIsUpcoming(event, new Date("2026-01-16T04:59:59.000Z")), true);
  assert.equal(eventIsUpcoming(event, new Date("2026-01-16T05:00:00.000Z")), false);
});

test("sold-out events retain their ticket URL but unsafe external links are not rendered", () => {
  const event = { sold_out: true, ticket_url: "https://tickets.example.invalid/event" };
  assert.equal(eventSoldOut(event), true);
  assert.equal(eventTicketUrl(event), event.ticket_url);
  assert.equal(safeWebUrl(event.ticket_url), event.ticket_url);
  assert.equal(safeWebUrl("javascript:alert(1)"), null);
  assert.equal(safeWebUrl("https://user:password@example.invalid/tickets"), null);
});
