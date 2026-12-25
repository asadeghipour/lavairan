const MAX_FILE_BYTES = 716_800;
const MAX_IMAGE_DIMENSION = 4096;
const MAX_IMAGE_PIXELS = 12_000_000;

export type ValidatedImage = {
  bytes: Uint8Array;
  contentType: "image/png" | "image/jpeg";
};

function validDimensions(width: number, height: number) {
  return width > 0 && height > 0 && width <= MAX_IMAGE_DIMENSION &&
    height <= MAX_IMAGE_DIMENSION && width * height <= MAX_IMAGE_PIXELS;
}

function pngCrc32(bytes: Uint8Array, start: number, end: number) {
  let crc = 0xffffffff;
  for (let index = start; index < end; index++) {
    crc ^= bytes[index];
    for (let bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
    }
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function isValidPng(bytes: Uint8Array) {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length < 45 || !signature.every((byte, index) => bytes[index] === byte)) return false;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let offset = 8;
  let sawHeader = false;
  let sawImageData = false;
  while (offset + 12 <= bytes.length) {
    const length = view.getUint32(offset);
    const chunkEnd = offset + 12 + length;
    if (chunkEnd > bytes.length) return false;
    const type = new TextDecoder().decode(bytes.subarray(offset + 4, offset + 8));
    if (view.getUint32(offset + 8 + length) !== pngCrc32(bytes, offset + 4, offset + 8 + length)) return false;
    if (!sawHeader) {
      if (type !== "IHDR" || length !== 13) return false;
      const width = view.getUint32(offset + 8);
      const height = view.getUint32(offset + 12);
      if (!validDimensions(width, height)) return false;
      sawHeader = true;
    } else if (type === "IHDR") {
      return false;
    }
    if (type === "IDAT") sawImageData = true;
    if (type === "IEND") {
      return length === 0 && sawImageData && chunkEnd === bytes.length;
    }
    offset = chunkEnd;
  }
  return false;
}

function isJpegStartOfFrame(marker: number) {
  return [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf].includes(marker);
}

function isValidJpeg(bytes: Uint8Array) {
  if (bytes.length < 16 || bytes[0] !== 0xff || bytes[1] !== 0xd8 ||
      bytes[bytes.length - 2] !== 0xff || bytes[bytes.length - 1] !== 0xd9) return false;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let offset = 2;
  let sawDimensions = false;
  let sawScan = false;
  while (offset < bytes.length - 2) {
    if (bytes[offset] !== 0xff) return false;
    while (bytes[offset] === 0xff) offset++;
    const marker = bytes[offset++];
    if (marker === 0xd9) break;
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
    if (offset + 2 > bytes.length) return false;
    const length = view.getUint16(offset);
    if (length < 2 || offset + length > bytes.length) return false;
    if (marker === 0xda) {
      if (!sawDimensions || length < 6 || offset + length >= bytes.length - 2) return false;
      sawScan = true;
      break;
    }
    if (isJpegStartOfFrame(marker)) {
      if (length < 8) return false;
      const height = view.getUint16(offset + 3);
      const width = view.getUint16(offset + 5);
      if (!validDimensions(width, height)) return false;
      sawDimensions = true;
    }
    offset += length;
  }
  return sawDimensions && sawScan;
}

export async function validatePngJpegImage(file: File): Promise<ValidatedImage | null> {
  if (file.size === 0 || file.size > MAX_FILE_BYTES) return null;
  const bytes = new Uint8Array(await file.arrayBuffer());
  if (file.type === "image/png" && isValidPng(bytes)) return { bytes, contentType: "image/png" };
  if (file.type === "image/jpeg" && isValidJpeg(bytes)) return { bytes, contentType: "image/jpeg" };
  return null;
}
