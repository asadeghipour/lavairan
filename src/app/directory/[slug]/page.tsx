import { Suspense } from "react";
import { notFound } from "next/navigation";
import { BusinessListings } from "@/components/business-listings";
import { DirectoryFrame } from "@/components/directory-frame";
import { LocationLink } from "@/components/location-link";
import { categoryName } from "@/lib/categories";
import { getLocationSelection, type SearchParams } from "@/lib/location";
import { getCategory, getCategoryListings, getDirectoryAds, getLocations } from "@/lib/supabase/public-data";

async function CategoryContent({ params, searchParams }: {
  params: Promise<{ slug: string }>;
  searchParams: Promise<SearchParams>;
}) {
  const [{ slug }, query, category, locations] = await Promise.all([
    params, searchParams, params.then(({ slug }) => getCategory(slug)), getLocations(),
  ]);
  if (!category) notFound();
  const { invalid, regionId, stateId, city } = getLocationSelection(query, locations);
  const [listings, ads] = await Promise.all([
    getCategoryListings(category.id, locations, regionId, stateId, city?.id ?? null),
    getDirectoryAds("category", category.id, regionId, stateId),
  ]);
  const preview = process.env.NODE_ENV === "development" && query.preview === "1";

  return (
    <DirectoryFrame ads={ads} preview={preview} invalidLocation={invalid} regionId={regionId}
      stateId={stateId} cityId={city?.id ?? null} pathname={`/directory/${encodeURIComponent(slug)}`}>
      <section className="directory-section">
        <div className="section-heading">
          <h2>{categoryName(category)}</h2>
          <LocationLink className="text-link" href="/directory">All categories ←</LocationLink>
        </div>
        {category.description && <p className="directory-intro">{category.description}</p>}
        <BusinessListings listings={listings} locations={locations} />
      </section>
    </DirectoryFrame>
  );
}

export default function CategoryPage(props: {
  params: Promise<{ slug: string }>;
  searchParams: Promise<SearchParams>;
}) {
  return <Suspense fallback={<main className="page-wrap">Loading category…</main>}><CategoryContent {...props} /></Suspense>;
}
