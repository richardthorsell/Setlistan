"use client";

import { usePathname } from "next/navigation";
import { useEffect, useRef } from "react";

// Counts page views in our own database (no cookies). Sends only the page path, without the query string, so no id or
// name goes along. Respects "Do Not Track".
export function PageViewTracker() {
  const pathname = usePathname();
  const last = useRef<string | null>(null);

  useEffect(() => {
    if (last.current === pathname) return;
    last.current = pathname;
    if (navigator.doNotTrack === "1") return;
    navigator.sendBeacon("/api/pv", JSON.stringify({ path: pathname }));
  }, [pathname]);

  return null;
}
