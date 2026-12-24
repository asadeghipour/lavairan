import { Suspense } from "react";
import { redirect } from "next/navigation";
import { CategoryGrid } from "@/components/category-grid";
import { DirectoryFrame } from "@/components/directory-frame";
import { getLocationSelection, type SearchParams } from "@/lib/location";
import { getCategories, getDirectoryAds, getLocations } from "@/lib/supabase/public-data";

async function DirectoryContent({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const params = await searchParams;
  if (typeof params.category === "string" && params.category) {
    const query = new URLSearchParams();
    for (const key of ["region", "state", "city", "preview"]) {
      if (typeof params[key] === "string") query.set(key, params[key]);
    }
    const search = query.toString();
    redirect(`/directory/${encodeURIComponent(params.category)}${search ? `?${search}` : ""}`);
  }
  const locations = await getLocations();
  const { invalid, regionId, stateId, city } = getLocationSelection(params, locations);
  const [categories, ads] = await Promise.all([
    getCategories(),
    getDirectoryAds("directory", null, regionId, stateId),
  ]);
  const preview = process.env.NODE_ENV === "development" && params.preview === "1";

  return (
    <DirectoryFrame ads={ads} preview={preview} invalidLocation={invalid} regionId={regionId}
      stateId={stateId} cityId={city?.id ?? null} pathname="/directory">
      <section className="directory-section">
        <div className="section-heading"><h2>Business directory</h2></div>
        <p className="directory-intro">Choose a category to explore businesses.</p>
        <CategoryGrid categories={categories} />
      </section>
    </DirectoryFrame>
  );
}

export default function DirectoryPage({ searchParams }: { searchParams: Promise<SearchParams> }) {
  return <Suspense fallback={<main className="page-wrap">Loading directory…</main>}><DirectoryContent searchParams={searchParams} /></Suspense>;
}
