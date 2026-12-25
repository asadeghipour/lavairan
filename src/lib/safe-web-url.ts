export function safeWebUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return (url.protocol === "https:" || url.protocol === "http:") &&
      !url.username && !url.password ? url.href : null;
  } catch {
    return null;
  }
}

export function businessWebsiteUrl(value: string | null): string | null {
  if (!value) return null;
  const trimmed = value.trim();
  if (!trimmed || /\s/.test(trimmed)) return null;
  if (/^[a-z][a-z0-9+.-]*:/i.test(trimmed)) return safeWebUrl(trimmed);
  return safeWebUrl(`https://${trimmed}`);
}

export function businessLogoUrl(value: string | null): string | null {
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!supabaseUrl || !value) return null;
  try {
    const base = new URL(supabaseUrl);
    const storedPath = /^business-logos\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/logo$/i;
    if (storedPath.test(value)) {
      return new URL(`/storage/v1/object/public/${value}`, base.origin).href;
    }
    const safe = safeWebUrl(value);
    if (!safe) return null;
    const logo = new URL(safe);
    const publicBucketPath = "/storage/v1/object/public/business-logos/";
    return logo.origin === base.origin && !logo.username && !logo.password &&
      logo.pathname.startsWith(publicBucketPath) ? logo.href : null;
  } catch {
    return null;
  }
}
