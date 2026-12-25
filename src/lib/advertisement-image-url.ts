import { safeWebUrl } from "@/lib/safe-web-url";

const ownedAdImagePath =
  /^ad-images\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/creative$/i;

export function advertisementImageUrl(value: string | null) {
  if (!value) return null;
  const match = ownedAdImagePath.exec(value);
  if (!match) return safeWebUrl(value);

  const base = safeWebUrl(process.env.NEXT_PUBLIC_SUPABASE_URL ?? null);
  if (!base) return null;
  try {
    const origin = new URL(base).origin;
    return new URL(`/storage/v1/object/public/${value}`, origin).href;
  } catch {
    return null;
  }
}
