import { isIP } from "node:net";

export function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function isSameOrigin(request: Request) {
  const origin = request.headers.get("origin");
  const host = request.headers.get("x-forwarded-host") ?? request.headers.get("host");
  if (!origin || !host) return false;
  try {
    const parsed = new URL(origin);
    const forwardedProtocol = request.headers.get("x-forwarded-proto")?.split(",")[0]?.trim();
    const protocol = forwardedProtocol ?? parsed.protocol.replace(":", "");
    return parsed.host.toLowerCase() === host.toLowerCase() &&
      (protocol === "https" ? parsed.protocol === "https:" : protocol === "http" && parsed.protocol === "http:");
  } catch {
    return false;
  }
}

export function trustedClientIp(headers: Headers) {
  const value = headers.get("x-real-ip")?.trim();
  return value && isIP(value) ? value : null;
}

