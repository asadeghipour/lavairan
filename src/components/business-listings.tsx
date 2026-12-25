import Image from "next/image";
import type { CategoryListing, Locations } from "@/lib/supabase/public-data";
import { businessLogoUrl, businessWebsiteUrl } from "@/lib/safe-web-url";

export function BusinessListings({ listings, locations }: {
  listings: CategoryListing[];
  locations: Locations;
}) {
  if (!listings.length) {
    return <p className="empty-state">No published businesses are available for this category and location yet.</p>;
  }

  return (
    <div className="directory-results" role="region" aria-label="Business listings">
      <ul className="business-list">
        {listings.map(({ id, tier, businesses: business }) => {
          const city = locations.cities.find((item) => item.id === business.city_id);
          const state = locations.states.find((item) => item.id === (business.state_id ?? city?.state_id));
          const locality = [city?.name, state?.name, business.zip_code].filter(Boolean).join(", ");
          const website = businessWebsiteUrl(business.website_url);
          const logo = businessLogoUrl(business.logo_url);
          return (
            <li className="business-card" key={id}>
              {logo && <Image className="business-logo" src={logo} alt={`${business.name} logo`}
                width={72} height={72} unoptimized referrerPolicy="no-referrer" />}
              <div className="business-heading">
                <h3>{business.name}</h3>
                {tier === "premium" && <span className="premium-badge">Premium</span>}
              </div>
              {business.description && <p>{business.description}</p>}
              {(business.street_address || locality) && (
                <address>{[business.street_address, locality].filter(Boolean).join(" · ")}</address>
              )}
              <div className="business-contact">
                {business.phone && <a href={`tel:${business.phone.replace(/[^\d+]/g, "")}`}>{business.phone}</a>}
                {business.email && <a href={`mailto:${encodeURIComponent(business.email)}`}>{business.email}</a>}
                {website && <a href={website} target="_blank" rel="noopener noreferrer">Visit website ↗</a>}
                {business.website_url && !website && <span>Website: {business.website_url}</span>}
              </div>
            </li>
          );
        })}
      </ul>
    </div>
  );
}
