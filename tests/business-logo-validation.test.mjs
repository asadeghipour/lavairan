import assert from "node:assert/strict";
import { test } from "node:test";
import { deflateSync } from "node:zlib";
import { validateBusinessLogo } from "../src/lib/business-logo-validation.ts";

function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const name = Buffer.from(type);
  const length = Buffer.alloc(4);
  length.writeUInt32BE(data.length);
  const crcInput = Buffer.concat([name, data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(crcInput));
  return Buffer.concat([length, crcInput, crc]);
}

function png(width = 1, height = 1) {
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8;
  header[9] = 6;
  const pixels = deflateSync(Buffer.from([0, 255, 0, 0, 255]));
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    pngChunk("IHDR", header),
    pngChunk("IDAT", pixels),
    pngChunk("IEND", Buffer.alloc(0)),
  ]);
}

function jpeg({ includeScan = true } = {}) {
  const frame = Buffer.from([0xff, 0xc0, 0x00, 0x0b, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00]);
  const scanHeader = Buffer.from([0xff, 0xda, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3f, 0x00]);
  return Buffer.concat([Buffer.from([0xff, 0xd8]), frame, scanHeader,
    ...(includeScan ? [Buffer.from([0x00])] : []), Buffer.from([0xff, 0xd9])]);
}

test("accepts well-formed PNG and JPEG logos", async () => {
  assert.equal((await validateBusinessLogo(new File([png()], "logo.png", { type: "image/png" })))?.contentType, "image/png");
  assert.equal((await validateBusinessLogo(new File([jpeg()], "logo.jpg", { type: "image/jpeg" })))?.contentType, "image/jpeg");
});

test("rejects malformed, mislabeled, oversized, and dimension-bomb images", async () => {
  assert.equal(await validateBusinessLogo(new File([Buffer.from("not png")], "fake.png", { type: "image/png" })), null);
  assert.equal(await validateBusinessLogo(new File([png()], "mislabeled.jpg", { type: "image/jpeg" })), null);
  assert.equal(await validateBusinessLogo(new File([png(4097, 1)], "wide.png", { type: "image/png" })), null);
  assert.equal(await validateBusinessLogo(new File([Buffer.alloc(716_801)], "large.png", { type: "image/png" })), null);
});

test("rejects a JPEG frame without an image scan", async () => {
  assert.equal(await validateBusinessLogo(new File([jpeg({ includeScan: false })], "empty.jpg", { type: "image/jpeg" })), null);
});
