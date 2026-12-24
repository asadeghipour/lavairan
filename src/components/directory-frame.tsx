import type { ReactNode } from "react";
import { Advertising } from "@/components/advertising";
import { PublicPageFrame } from "@/components/public-page-frame";
import type { getDirectoryAds } from "@/lib/supabase/public-data";

const topPositions = [1, 2].map((number) => ({
  kind: "top_banner" as const, number, label: `Rotating top banner ${number}`,
}));
export function DirectoryFrame({ ads, preview, invalidLocation, regionId, stateId, cityId, pathname, children }: {
  ads: Awaited<ReturnType<typeof getDirectoryAds>>;
  preview: boolean;
  invalidLocation: boolean;
  regionId: string | null;
  stateId: number | null;
  cityId: string | null;
  pathname: string;
  children: ReactNode;
}) {
  return (
    <PublicPageFrame ads={ads} preview={preview} invalidLocation={invalidLocation} regionId={regionId}
      stateId={stateId} cityId={cityId} pathname={pathname}
      topAds={<Advertising ads={ads} positions={topPositions} preview={preview} className="top-ads rotating-ads" />}>
      {children}
    </PublicPageFrame>
  );
}
