export function categoryName(category: { slug: string; name: string }) {
  return category.slug === "medical-billing-services" && category.name === "Medical Billing Services"
    ? "Medical Billing & RCM" : category.name;
}
