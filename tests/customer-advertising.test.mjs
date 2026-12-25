import assert from "node:assert/strict";
import fs from "node:fs";
import Module from "node:module";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const filename = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "src", "lib", "customer-advertising.ts");
const compiled = ts.transpileModule(fs.readFileSync(filename, "utf8"), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
const helperModule = new Module(filename);
helperModule.filename = filename;
helperModule.paths = Module._nodeModulePaths(path.dirname(filename));
helperModule._compile(compiled, filename);
const { buildCustomerAdOptions, customerAdOptionLabel } = helperModule.exports;

const now = new Date("2026-03-15T12:00:00.000Z");
const productTypeId = "22222222-2222-4222-8222-222222222222";
const planIds = {
  state: "11111111-1111-4111-8111-111111111111",
  regional: "33333333-3333-4333-8333-333333333333",
  nationwide: "44444444-4444-4444-8444-444444444444",
  disabled: "55555555-5555-4555-8555-555555555555",
};
const positions = [
  { id: 1, page: "homepage", position_type: "top_banner", position_number: 1, coverage: "flexible", strategy: "rotating", ad_size: "small", enabled: true },
  { id: 2, page: "homepage", position_type: "top_banner", position_number: 2, coverage: "flexible", strategy: "rotating", ad_size: "small", enabled: true },
  { id: 3, page: "directory", position_type: "right_sidebar", position_number: 1, coverage: "nationwide", strategy: "fixed", ad_size: "medium", enabled: true },
  { id: 4, page: "events", position_type: "top_banner", position_number: 1, coverage: "regional", strategy: "fixed", ad_size: "large", enabled: false },
];
const dimensions = [
  { plan_id: planIds.state, page: "homepage", position_type: "top_banner", ad_size: "small", coverage: "state", strategy: "rotating", duration_days: null },
  { plan_id: planIds.regional, page: "homepage", position_type: "top_banner", ad_size: "small", coverage: "regional", strategy: "rotating", duration_days: null },
  { plan_id: planIds.nationwide, page: "directory", position_type: "right_sidebar", ad_size: "medium", coverage: "nationwide", strategy: "fixed", duration_days: null },
  { plan_id: planIds.disabled, page: "events", position_type: "top_banner", ad_size: "large", coverage: "regional", strategy: "fixed", duration_days: null },
];
const plans = [
  ...Object.values(planIds).map((id) => ({
    id, name: "Configured calendar plan", product_type_id: productTypeId,
    billing_model: "calendar_month", billing_period: null, is_purchasable: true,
  })),
];
const prices = [
  ...Object.values(planIds).map((plan_id, index) => ({
    id: `price-current-${index}`, plan_id, price_cents: 12000,
    valid_from: "2026-01-01T00:00:00.000Z", valid_until: null, created_at: "2025-12-01T00:00:00.000Z",
  })),
  { id: "price-expired", plan_id: "66666666-6666-4666-8666-666666666666", price_cents: 100, valid_from: "2025-01-01T00:00:00.000Z", valid_until: "2026-01-01T00:00:00.000Z", created_at: "2025-01-01T00:00:00.000Z" },
];
const productTypes = [{ id: productTypeId, name: "Advertisement" }];

test("catalog omits disabled, unpriced, and invalid product configurations", () => {
  const options = buildCustomerAdOptions(positions, dimensions, plans, prices, productTypes, {}, now);
  assert.equal(options.length, 3);
  const homepageOptions = options.filter((option) => option.page === "homepage");
  assert.equal(homepageOptions.length, 2);
  assert.ok(homepageOptions.every((option) => option.positionNumbers.length === 2));
  assert.ok(homepageOptions.every((option) => option.priceCents === 12000));
  assert.ok(homepageOptions.every((option) => option.annualPriceCents === null));
});

test("regional layouts can expose regional and state coverage but nationwide layouts stay nationwide", () => {
  const regionalAndState = buildCustomerAdOptions(
    positions,
    dimensions,
    plans,
    prices,
    productTypes,
    { [planIds.state]: 129600, [planIds.regional]: 129600 },
    now,
  );
  const homepageOptions = regionalAndState.filter((option) => option.page === "homepage");
  assert.deepEqual(homepageOptions.map((option) => option.targetCoverage).sort(), ["regional", "state"]);
  assert.ok(homepageOptions.every((option) => option.annualPriceCents === 129600));
  assert.ok(homepageOptions.every((option) => customerAdOptionLabel(option).includes("Homepage")));

  const nationwidePosition = [positions[2]];
  const nationwideDimension = [dimensions[2]];
  const nationwide = buildCustomerAdOptions(
    nationwidePosition,
    nationwideDimension,
    plans,
    prices,
    productTypes,
    {},
    now,
  );
  assert.equal(nationwide.length, 1);
  assert.equal(nationwide[0].targetCoverage, "nationwide");
});
