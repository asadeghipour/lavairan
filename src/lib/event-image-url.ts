import { safeWebUrl } from "@/lib/safe-web-url";

const storedEventImagePath =
  /^event-images\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/image$/i;

export function eventImageUrl(value: string | null) {
  if (!value) return null;
  if (!storedEventImagePath.test(value)) return safeWebUrl(value);
  const base = safeWebUrl(process.env.NEXT_PUBLIC_SUPABASE_URL ?? null);
  if (!base) return null;
  try {
    return new URL(`/storage/v1/object/public/${value}`, new URL(base).origin).href;
  } catch {
    return null;
  }
}
