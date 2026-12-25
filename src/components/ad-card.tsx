import type { Database } from "@/types/database.types";
import { advertisementImageUrl } from "@/lib/advertisement-image-url";
import { safeWebUrl } from "@/lib/safe-web-url";

export type VisibleAd = Database["public"]["Functions"]["get_visible_ad_positions"]["Returns"][number];

export function AdCard({ ad }: { ad: VisibleAd }) {
  const link = safeWebUrl(ad.landing_url);
  const image = advertisementImageUrl(ad.image_url);
  if (!link) return null;
  return (
    <a className="ad-card" href={link} target="_blank" rel="noopener noreferrer sponsored">
      {image ? (
        // Customer media is rendered directly so the server does not fetch arbitrary URLs.
        // eslint-disable-next-line @next/next/no-img-element
        <img src={image} alt={ad.title} referrerPolicy="no-referrer" />
      ) : <span className="ad-copy"><strong>{ad.title}</strong>{ad.content && <span>{ad.content}</span>}</span>}
      <span className="ad-disclosure">Advertisement</span>
    </a>
  );
}
