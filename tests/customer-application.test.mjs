import assert from "node:assert/strict";
import fs from "node:fs";
import Module from "node:module";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const filename = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "src", "lib", "customer-application.ts");
const compiled = ts.transpileModule(fs.readFileSync(filename, "utf8"), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
const applicationModule = new Module(filename);
applicationModule.filename = filename;
applicationModule.paths = Module._nodeModulePaths(path.dirname(filename));
applicationModule._compile(compiled, filename);
const { readApplication, validateApplication } = applicationModule.exports;

const valid = {
  fullName: "Example Person", businessName: "Example Organization", description: "A local business.",
  email: "person@example.invalid", phone: "+1 (202) 555-0123", website: "",
  stateId: "5", city: "Example City", categoryId: "11111111-1111-4111-8111-111111111111",
};

test("normalizes input and accepts an optional website", () => {
  const form = new FormData();
  for (const [key, value] of Object.entries(valid)) form.set(key, ` ${value} `);
  form.set("email", " PERSON@EXAMPLE.INVALID ");
  const values = readApplication(form);
  assert.equal(values.email, valid.email);
  assert.equal(validateApplication(values), null);
  assert.equal(validateApplication({ ...values, website: "https://example.invalid/path" }), null);
});

test("enforces length and required fields", () => {
  assert.equal(validateApplication({ ...valid, description: "x".repeat(500) }), null);
  assert.match(validateApplication({ ...valid, description: "x".repeat(501) }), /500/);
  for (const key of ["fullName", "businessName", "description", "email", "phone", "stateId", "city", "categoryId"]) {
    assert.ok(validateApplication({ ...valid, [key]: "" }), `${key} must be required`);
  }
});

test("rejects malformed or unsafe contact and selection values", () => {
  for (const website of ["javascript:alert(1)", "https://user:pass@example.invalid", "https://", "https://exa mple.invalid"]) {
    assert.ok(validateApplication({ ...valid, website }), website);
  }
  for (const phone of ["abc", "123", "1234567890123456", "+1<script>1234567"]) {
    assert.ok(validateApplication({ ...valid, phone }), phone);
  }
  assert.ok(validateApplication({ ...valid, email: "person@example" }));
  assert.ok(validateApplication({ ...valid, stateId: "32768" }));
  assert.ok(validateApplication({ ...valid, categoryId: "not-a-uuid" }));
});
