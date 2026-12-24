import { AdCard, type VisibleAd } from "@/components/ad-card";
import { RotatingAd } from "@/components/rotating-ad";
import { safeWebUrl } from "@/lib/safe-web-url";

type Position = {
  kind: "top_banner" | "left_sidebar" | "right_sidebar";
  number: number;
  label?: string;
  coverage?: "Nationwide or regional" | "Regional only";
};

export function Advertising({
  ads,
  positions,
  preview,
  className,
}: {
  ads: VisibleAd[];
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
        const label = position.label ?? (position.kind === "top_banner"
          ? `${position.number <= 2 ? "Fixed" : "Rotating"} top banner ${position.number <= 2 ? position.number : position.number - 2}`
          : `${position.kind === "left_sidebar" ? "Left" : "Right"} sidebar ${position.number}`);
        const link = safeWebUrl(ad?.landing_url ?? null);
        const creative = ad && link && (
          className.split(" ").includes("rotating-ads")
            ? <RotatingAd ad={ad} key={`${position.kind}-${position.number}`} />
            : <AdCard ad={ad} key={`${position.kind}-${position.number}`} />
        );
        return creative ? (
          preview && position.coverage ? (
            <div className="preview-ad-slot" key={`${position.kind}-${position.number}`}>
              <small className="preview-coverage">{position.coverage}</small>{creative}
            </div>
          ) : creative
        ) : preview ? (
          <div className="ad-placeholder" key={`${position.kind}-${position.number}`}>
            <span>DEVELOPMENT PREVIEW</span><strong>{label}</strong>
            {position.coverage && <small>{position.coverage}</small>}
            <small>Vacant advertising position</small>
          </div>
        ) : null;
      })}
    </div>
  );
}
