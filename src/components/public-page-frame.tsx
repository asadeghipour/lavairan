import Link from "next/link";
import type { ReactNode } from "react";
import { AdRefresh } from "@/components/ad-refresh";
import { Advertising } from "@/components/advertising";
import { HeritageBanner } from "@/components/heritage-banner";
import type { getDirectoryAds } from "@/lib/supabase/public-data";

const leftPositions = [1, 2, 3, 4].map((number) => ({ kind: "left_sidebar" as const, number }));
const rightPositions = [1, 2, 3, 4].map((number) => ({ kind: "right_sidebar" as const, number }));
const homeLeftPositions = [1, 2, 3, 4, 5].map((number) => ({
  kind: "left_sidebar" as const, number,
  coverage: number <= 2 || number === 5 ? "Nationwide or regional" as const : "Regional only" as const,
}));
const homeRightPositions = [1, 2, 3, 4, 5].map((number) => ({
  kind: "right_sidebar" as const, number,
  coverage: number <= 2 ? "Nationwide or regional" as const : "Regional only" as const,
}));

export function PublicPageFrame({ ads, topAds, centerBanner, preview, invalidLocation, regionId, stateId, cityId, pathname, children }: {
  ads: Awaited<ReturnType<typeof getDirectoryAds>>;
  topAds: ReactNode;
  centerBanner?: ReactNode;
  preview: boolean;
  invalidLocation: boolean;
  regionId: string | null;
  stateId: number | null;
  cityId: string | null;
  pathname: string;
  children: ReactNode;
}) {
  const query = new URLSearchParams();
  if (regionId) query.set("region", regionId);
  if (stateId !== null) query.set("state", String(stateId));
  if (cityId) query.set("city", cityId);
  if (!preview) query.set("preview", "1");
  const search = query.toString();
  const previewHref = search ? `${pathname}?${search}` : pathname;

  return (
    <main className={centerBanner ? "public-page home-page" : "public-page"}>
      <AdRefresh />
      <div className="page-wrap">
        <div className="content-layout">
          <Advertising ads={ads} positions={centerBanner ? homeLeftPositions : leftPositions} preview={preview} className="side-ads left-ads" />
          <div className="main-content">
            {centerBanner ?? <HeritageBanner compact />}
            {topAds}
            <div>
              {process.env.NODE_ENV === "development" && (
                <div className="preview-bar">
                  <span>{preview ? "Development preview: vacant advertising positions are visible." : "Development tools"}</span>
                  <Link href={previewHref}>{preview ? "Exit layout preview" : "Preview all ad positions"} →</Link>
                </div>
              )}
              {invalidLocation && <p className="location-notice" role="status">That location selection is unavailable. Showing nationwide content.</p>}
              {children}
            </div>
          </div>
          <Advertising ads={ads} positions={centerBanner ? homeRightPositions : rightPositions} preview={preview} className="side-ads right-ads" />
        </div>
      </div>
    </main>
  );
}
