import assert from "node:assert/strict";
import fs from "node:fs";
import Module from "node:module";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const filename = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "src", "lib", "events.ts");
const compiled = ts.transpileModule(fs.readFileSync(filename, "utf8"), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
const eventModule = new Module(filename);
eventModule.filename = filename;
eventModule.paths = Module._nodeModulePaths(path.dirname(filename));
eventModule._compile(compiled, filename);
const { eventIsUpcoming, eventMatchesLocation } = eventModule.exports;

const event = {
  start_date: "2026-12-23", end_date: "2026-12-23", end_time: "23:00:00",
  event_timezone: "America/Los_Angeles", city_id: "la", state_id: 5,
  region_id: null, is_nationwide: false,
};
const locations = {
  cities: [{ id: "la", state_id: 5 }, { id: "sf", state_id: 5 }],
  regionStates: [{ region_id: "west", state_id: 5 }],
};

test("expiration uses the event time zone and the calculated end timestamp", () => {
  assert.equal(eventIsUpcoming(event, new Date("2026-12-24T05:30:00Z")), true);
  assert.equal(eventIsUpcoming(event, new Date("2026-12-24T07:00:00Z")), false);
  assert.equal(eventIsUpcoming({ ...event, event_timezone: "America/New_York" }, new Date("2026-12-24T05:30:00Z")), false);
  assert.equal(eventIsUpcoming({ ...event, end_time: null }, new Date("2026-12-24T07:30:00Z")), true);
  assert.equal(eventIsUpcoming({ ...event, ends_at: "2026-12-24T07:00:00Z" }, new Date("2026-12-24T07:00:00Z")), false);
});

test("expiration resolves repeated and skipped daylight-saving times", () => {
  const repeated = { ...event, start_date: "2026-11-01", end_date: "2026-11-01", end_time: "01:30:00" };
  assert.equal(eventIsUpcoming(repeated, new Date("2026-11-01T08:45:00Z")), true);
  assert.equal(eventIsUpcoming(repeated, new Date("2026-11-01T09:30:00Z")), false);
  const skipped = { ...event, start_date: "2026-03-08", end_date: "2026-03-08", end_time: "02:30:00" };
  assert.equal(eventIsUpcoming(skipped, new Date("2026-03-08T10:29:00Z")), true);
  assert.equal(eventIsUpcoming(skipped, new Date("2026-03-08T10:30:00Z")), false);
});

test("geographic filtering includes nationwide events and the selected region, state or city", () => {
  assert.equal(eventMatchesLocation(event, locations, "west", null, null), true);
  assert.equal(eventMatchesLocation(event, locations, null, 5, "la"), true);
  assert.equal(eventMatchesLocation(event, locations, null, 5, "sf"), false);
  assert.equal(eventMatchesLocation(event, locations, null, 46, null), false);
  assert.equal(eventMatchesLocation({ ...event, is_nationwide: true }, locations, null, 46, null), true);
});
