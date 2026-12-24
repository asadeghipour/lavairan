"use client";

import Link from "next/link";
import { useSearchParams } from "next/navigation";
import type { ReactNode } from "react";

export function LocationLink({ href, children, className, "aria-label": ariaLabel }: {
  href: string;
  children: ReactNode;
  className?: string;
  "aria-label"?: string;
}) {
  const params = useSearchParams();
  const query = new URLSearchParams();
  for (const key of ["region", "state", "city", "preview"]) {
    const value = params.get(key);
    if (value) query.set(key, value);
  }
  const search = query.toString();
  return <Link href={search ? `${href}?${search}` : href} className={className} aria-label={ariaLabel}>{children}</Link>;
}
