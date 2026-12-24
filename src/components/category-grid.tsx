import { LocationLink } from "@/components/location-link";

const categoryIcons: Record<string, string> = {
  medical: "✚", dental: "✧", legal: "⚖", accounting: "▤",
  "medical-billing-services": "⊞", technology: "⌘", "real-estate": "⌂",
  restaurants: "♨", retail: "◇", travel: "✈", insurance: "◈",
  automotive: "◉", education: "✎", "beauty-and-wellness": "✿",
  "home-services": "⌁", "other-services": "✦",
};

export function CategoryGrid({ categories }: {
  categories: { id: string; slug: string; name: string }[];
}) {
  if (!categories.length) return <p className="empty-state">No categories are available right now.</p>;

  return (
    <div className="category-grid">
      {categories.map((category) => (
        <LocationLink className="category-card" href={`/directory/${encodeURIComponent(category.slug)}`} key={category.id}>
          <span className="category-icon" aria-hidden="true">{categoryIcons[category.slug] ?? "✦"}</span>
          <span className="category-name">{category.name}</span>
        </LocationLink>
      ))}
    </div>
  );
}
