"use client";

import { useState } from "react";
import { AdCard, type VisibleAd } from "@/components/ad-card";

export function RotatingAd({ ad }: { ad: VisibleAd }) {
  const [current, setCurrent] = useState(ad);
  const [previous, setPrevious] = useState<VisibleAd | null>(null);
  if (current !== ad) {
    if (current.ad_id !== ad.ad_id) setPrevious(current);
    setCurrent(ad);
  }
  return (
    <div className="rotating-ad">
      <div key={ad.ad_id} className={previous ? "rotating-ad-enter" : undefined}><AdCard ad={ad} /></div>
      {previous && (
        <div key={`${previous.ad_id}-${ad.ad_id}`} className="rotating-ad-exit" aria-hidden="true" inert
          onAnimationEnd={(event) => { if (event.target === event.currentTarget) setPrevious(null); }}>
          <AdCard ad={previous} />
        </div>
      )}
    </div>
  );
}
