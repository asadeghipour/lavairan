"use client";

import { usePathname } from "next/navigation";
import { HeritageBanner } from "@/components/heritage-banner";

export function SharedHeritageBanner() {
  return usePathname() === "/" ? null : <HeritageBanner />;
}
