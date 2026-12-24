import { LocationLink } from "@/components/location-link";
import { categoryName } from "@/lib/categories";

const categoryIcons: Record<string, { path: string; color: string }> = {
  medical: { path: "M12 3v18M3 12h18", color: "#b03052" },
  dental: { path: "M8 3c-3 0-5 2-5 5 0 4 2 4 3 10 1 4 3 4 4 0l1-4h2l1 4c1 4 3 4 4 0 1-6 3-6 3-10 0-3-2-5-5-5-2 0-3 1-4 1S10 3 8 3Z", color: "#087f8c" },
  legal: { path: "M12 3v17M5 21h14M4 7h16M6 7l-4 7h8L6 7Zm12 0-4 7h8l-4-7Z", color: "#8052a2" },
  accounting: { path: "M5 3h14v18H5zM8 7h8M8 11h2m4 0h2m-8 4h2m4 0h2m-8 4h2m4 0h2", color: "#4269a5" },
  "medical-billing-services": { path: "M5 3h14v18H5zM8 7h8M8 11h8M12 14v5m-2-2.5h4", color: "#8d4770" },
  technology: { path: "M3 4h18v13H3zM8 21h8m-4-4v4M8 8l-2 2 2 2m8-4 2 2-2 2", color: "#326b9a" },
  "real-estate": { path: "M3 11 12 4l9 7M5 10v10h14V10M10 20v-6h4v6", color: "#21806b" },
  restaurants: { path: "M4 3v6c0 3 4 3 4 0V3M6 3v18M16 21V3c-3 2-4 7-4 10h4", color: "#b85b37" },
  retail: { path: "M4 8h16l-1 13H5L4 8Zm4 0V6a4 4 0 0 1 8 0v2", color: "#a63b75" },
  travel: { path: "M3 12l18-8-6 17-3-7-9-2Zm9 2 9-10", color: "#267f9a" },
  insurance: { path: "M12 3 4 6v5c0 5 3 8 8 10 5-2 8-5 8-10V6l-8-3Zm-4 9 3 3 5-6", color: "#416eac" },
  automotive: { path: "M5 16h14l-2-7H7l-2 7ZM5 16v3m14-3v3M4 16h16M8 16h.01M16 16h.01", color: "#9b5942" },
  education: { path: "M2 9l10-5 10 5-10 5L2 9Zm4 2v5c4 3 8 3 12 0v-5m3-1v6", color: "#72569e" },
  "beauty-and-wellness": { path: "M12 20c-5-1-8-4-8-8 3 0 6 1 8 4 2-3 5-4 8-4 0 4-3 7-8 8Zm0-4C8 12 8 8 12 4c4 4 4 8 0 12Z", color: "#ae4c84" },
  "home-services": { path: "M3 11l9-7 9 7M5 10v10h14V10m-9 5 4 4m-1-6 3 3", color: "#99712b" },
  "other-services": { path: "M12 3v3m0 12v3M3 12h3m12 0h3M5.5 5.5l2 2m9 9 2 2m0-13-2 2m-9 9-2 2M12 8l1 3 3 1-3 1-1 3-1-3-3-1 3-1 1-3Z", color: "#526c87" },
};

export function CategoryGrid({ categories }: {
  categories: { id: string; slug: string; name: string }[];
}) {
  if (!categories.length) return <p className="empty-state">No categories are available right now.</p>;

  return (
    <div className="category-grid">
      {categories.map((category) => {
        const icon = categoryIcons[category.slug] ?? categoryIcons["other-services"];
        return (
          <LocationLink className="category-card" href={`/directory/${encodeURIComponent(category.slug)}`} key={category.id}>
            <span className="category-icon" style={{ backgroundColor: icon.color }} aria-hidden="true">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
                <path d={icon.path} />
              </svg>
            </span>
            <span className="category-name">{categoryName(category)}</span>
          </LocationLink>
        );
      })}
    </div>
  );
}
