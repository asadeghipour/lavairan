import assert from "node:assert/strict";
import fs from "node:fs";
import Module from "node:module";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import React from "react";
import { renderToStaticMarkup } from "react-dom/server";
import ts from "typescript";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
function loadComponent(relativePath, mocks) {
  const filename = path.join(root, relativePath);
  const compiled = ts.transpileModule(fs.readFileSync(filename, "utf8"), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX },
  }).outputText;
  const componentModule = new Module(filename);
  componentModule.filename = filename;
  componentModule.paths = Module._nodeModulePaths(path.dirname(filename));
  componentModule.require = function (id) {
    return Object.hasOwn(mocks, id) ? mocks[id] : Module.prototype.require.call(this, id);
  };
  componentModule._compile(compiled, filename);
  return componentModule.exports;
}

const { EventCards } = loadComponent("src/components/event-cards.tsx", {
  "@/components/location-link": { LocationLink: ({ children }) => React.createElement("a", null, children) },
  "@/lib/events": { eventDate: () => "Dec", eventLocation: () => "Location", eventSoldOut: () => false },
  "@/lib/safe-web-url": { safeWebUrl: (url) => url },
});
const { Advertising } = loadComponent("src/components/advertising.tsx", {
  "@/components/ad-card": { AdCard: () => React.createElement("a", null, "Customer advertisement") },
  "@/components/rotating-ad": { RotatingAd: () => React.createElement("a", null, "Rotating advertisement") },
  "@/lib/safe-web-url": { safeWebUrl: (url) => url },
});

test("empty homepage preview shows three placeholders, but public and populated views do not", () => {
  const render = (events, previewEmpty) => renderToStaticMarkup(
    React.createElement(EventCards, { events, locations: {}, previewEmpty }),
  );
  assert.equal((render([], true).match(/class="event-card event-placeholder"/g) ?? []).length, 3);
  assert.match(render([], false), /There are no upcoming events/);
  const populated = render([{ id: "1", title: "Real event", start_date: "2026-12-24" }], true);
  assert.match(populated, /Real event/);
  assert.doesNotMatch(populated, /event-placeholder/);
});

test("homepage coverage remains visible in preview for both vacant and occupied positions", () => {
  const positions = [{ kind: "left_sidebar", number: 1, coverage: "Nationwide or regional" }];
  const render = (ads, preview) => renderToStaticMarkup(
    React.createElement(Advertising, { ads, positions, preview, className: "side-ads" }),
  );
  assert.match(render([], true), /Nationwide or regional/);
  assert.equal(render([], false), "");
  const ad = { position_type: "left_sidebar", position_number: 1, landing_url: "https://example.invalid" };
  assert.match(render([ad], true), /Nationwide or regional/);
  assert.doesNotMatch(render([ad], false), /Nationwide or regional/);
});
