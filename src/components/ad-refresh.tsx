"use client";

import { useRouter } from "next/navigation";
import { useEffect } from "react";

export function AdRefresh() {
  const router = useRouter();

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;
    function schedule() {
      timer = setTimeout(() => {
        if (document.visibilityState === "visible") router.refresh();
        schedule();
      }, 10_000 - (Date.now() % 10_000) + 100);
    }
    function refreshOnReturn() {
      if (document.visibilityState === "visible") router.refresh();
    }
    schedule();
    document.addEventListener("visibilitychange", refreshOnReturn);
    return () => {
      clearTimeout(timer);
      document.removeEventListener("visibilitychange", refreshOnReturn);
    };
  }, [router]);

  return null;
}
