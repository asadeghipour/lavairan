import assert from "node:assert/strict";
import fs from "node:fs";
import Module from "node:module";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const filename = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "src", "lib", "payments", "configuration.ts");
const source = fs.readFileSync(filename, "utf8").replace('import "server-only";', "");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;
const configModule = new Module(filename);
configModule.filename = filename;
configModule.paths = Module._nodeModulePaths(path.dirname(filename));
const originalRequire = configModule.require.bind(configModule);
configModule.require = (request) => request === "./helcim-provider"
  ? { createHelcimProvider: (config) => ({ config }) }
  : originalRequire(request);
configModule._compile(compiled, filename);
const { getConfiguredCurrency, getPaymentConfiguration, isPaymentConfigured } = configModule.exports;

const completeSettings = {
  HELCIM_MODE: "test",
  HELCIM_API_TOKEN: "synthetic-server-token",
  HELCIM_WEBHOOK_VERIFIER_TOKEN: Buffer.alloc(32, 7).toString("base64"),
  HELCIM_CURRENCY: "CAD",
  PAYMENT_RENEWAL_CRON_SECRET: "synthetic-cron-secret-with-at-least-32-bytes",
  NODE_ENV: "development",
};

test("checkout configuration fails closed until all required settings are valid", () => {
  assert.equal(getPaymentConfiguration(completeSettings).currency, "CAD");
  assert.equal(isPaymentConfigured(completeSettings), true);
  assert.equal(getConfiguredCurrency({ HELCIM_CURRENCY: "USD" }), "USD");
  assert.equal(getConfiguredCurrency({ HELCIM_CURRENCY: "EUR" }), null);

  for (const key of Object.keys(completeSettings)) {
    if (key === "NODE_ENV") continue;
    const incomplete = { ...completeSettings };
    delete incomplete[key];
    assert.equal(getPaymentConfiguration(incomplete), null, `${key} must be required`);
  }
  assert.equal(getPaymentConfiguration({
    ...completeSettings,
    HELCIM_WEBHOOK_VERIFIER_TOKEN: "not-valid-base64",
  }), null);
});

test("live mode is rejected outside production", () => {
  assert.equal(getPaymentConfiguration({ ...completeSettings, HELCIM_MODE: "live" }), null);
  assert.ok(getPaymentConfiguration({
    ...completeSettings,
    HELCIM_MODE: "live",
    NODE_ENV: "production",
  }));
});
