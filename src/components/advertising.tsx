import type { Database } from "@/types/database.types";

type Ad = Database["public"]["Functions"]["get_visible_ad_positions"]["Returns"][number];
type Position = { kind: "top_banner" | "left_sidebar" | "right_sidebar"; number: number };

function safeWebUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === "https:" || url.protocol === "http:" ? url.href : null;
  } catch {
    return null;
  }
}

export function Advertising({
  ads,
  positions,
  preview,
  className,
}: {
  ads: Ad[];
  positions: Position[];
  preview: boolean;
  className: string;
}) {
  const slots = positions.flatMap((position) => {
    const ad = ads.find((item) => item.position_type === position.kind && item.position_number === position.number);
    if (!ad && !preview) return [];
    return [{ position, ad }];
  });
  if (!slots.length) return null;

  return (
    <div className={className} aria-label="Advertising">
      {slots.map(({ position, ad }) => {
        const label = position.kind === "top_banner"
          ? `${position.number <= 2 ? "Fixed" : "Rotating"} top banner ${position.number <= 2 ? position.number : position.number - 2}`
          : `${position.kind === "left_sidebar" ? "Left" : "Right"} sidebar ${position.number}`;
        const link = safeWebUrl(ad?.landing_url ?? null);
        const image = safeWebUrl(ad?.image_url ?? null);
        return ad && link ? (
          <a className="ad-card" key={`${position.kind}-${position.number}`} href={link} target="_blank" rel="noopener noreferrer sponsored">
            {image ? (
              // Customer media is rendered directly so the server does not fetch arbitrary URLs.
              // eslint-disable-next-line @next/next/no-img-element
              <img src={image} alt={ad.title} referrerPolicy="no-referrer" />
            ) : <span className="ad-copy"><strong>{ad.title}</strong>{ad.content && <span>{ad.content}</span>}</span>}
            <span className="ad-disclosure">Advertisement</span>
          </a>
        ) : preview ? (
          <div className="ad-placeholder" key={`${position.kind}-${position.number}`}>
            <span>DEVELOPMENT PREVIEW</span><strong>{label}</strong>
            <small>Vacant advertising position</small>
          </div>
        ) : null;
      })}
    </div>
  );
}
