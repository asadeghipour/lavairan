import type { Database } from "@/types/database.types";

type Position = Pick<Database["public"]["Tables"]["ad_positions"]["Row"],
  "id" | "page" | "position_type" | "position_number" | "coverage" | "strategy" | "ad_size" | "enabled">;
type Dimension = Pick<Database["public"]["Tables"]["ad_pricing_dimensions"]["Row"],
  "plan_id" | "page" | "position_type" | "ad_size" | "coverage" | "strategy" | "duration_days">;
type Plan = Pick<Database["public"]["Tables"]["pricing_plans"]["Row"],
  "id" | "name" | "product_type_id" | "billing_model" | "billing_period" | "is_purchasable">;
type Price = Pick<Database["public"]["Tables"]["pricing"]["Row"],
  "id" | "plan_id" | "price_cents" | "valid_from" | "valid_until" | "created_at">;
type ProductType = Pick<Database["public"]["Tables"]["product_types"]["Row"], "id" | "name">;

export type CustomerAdOption = {
  id: string;
  positionId: number;
  positionNumbers: number[];
  page: Position["page"];
  positionType: Position["position_type"];
  strategy: Position["strategy"];
  adSize: NonNullable<Position["ad_size"]>;
  targetCoverage: Dimension["coverage"];
  planId: string;
  planName: string;
  billingModel: Plan["billing_model"];
  billingPeriod: number | null;
  priceCents: number;
  annualPriceCents: number | null;
};

const pageNames: Record<Position["page"], string> = {
  homepage: "Homepage",
  directory: "Directory",
  category: "Category pages",
  events: "Events",
};

const positionNames: Record<Position["position_type"], string> = {
  top_banner: "Top banner",
  left_sidebar: "Left sidebar",
  right_sidebar: "Right sidebar",
};

const coverageNames: Record<Dimension["coverage"], string> = {
  nationwide: "Nationwide",
  regional: "Regional",
  state: "State",
};

export function customerAdOptionLabel(option: CustomerAdOption) {
  const placement = `${pageNames[option.page]} · ${positionNames[option.positionType]} · ${option.strategy}`;
  const coverage = coverageNames[option.targetCoverage];
  const size = `${option.adSize} image`;
  const duration = option.billingModel === "calendar_month"
    ? "monthly"
    : `${option.billingPeriod ?? "configured"} days`;
  return `${placement} · ${coverage} · ${size} · ${option.planName} (${duration})`;
}

export function buildCustomerAdOptions(
  positions: Position[],
  dimensions: Dimension[],
  plans: Plan[],
  prices: Price[],
  productTypes: ProductType[],
  annualPrices: Record<string, number | null>,
  now = new Date(),
): CustomerAdOption[] {
  const productTypeNames = new Map(productTypes.map((product) => [product.id, product.name]));
  const planById = new Map(plans.map((plan) => [plan.id, plan]));
  const activePrices = prices.filter((price) => {
    const from = new Date(price.valid_from).getTime();
    const until = price.valid_until === null ? Number.POSITIVE_INFINITY : new Date(price.valid_until).getTime();
    return from <= now.getTime() && until > now.getTime();
  });
  const priceByPlan = new Map<string, Price>();
  for (const price of activePrices) {
    const current = priceByPlan.get(price.plan_id);
    if (!current || price.valid_from > current.valid_from ||
        price.valid_from === current.valid_from && price.created_at > current.created_at) {
      priceByPlan.set(price.plan_id, price);
    }
  }

  const grouped = new Map<string, {
    positionIds: number[];
    positionNumbers: number[];
    position: Position;
    dimension: Dimension;
    plan: Plan;
    price: Price;
  }>();
  for (const position of positions) {
    if (!position.enabled || position.ad_size === null) continue;
    for (const dimension of dimensions) {
      if (dimension.page !== position.page || dimension.position_type !== position.position_type ||
          dimension.ad_size !== position.ad_size || dimension.strategy !== position.strategy ||
          (position.coverage !== "flexible" &&
            position.coverage !== (dimension.coverage === "nationwide" ? "nationwide" : "regional"))) {
        continue;
      }
      const plan = planById.get(dimension.plan_id);
      const price = priceByPlan.get(dimension.plan_id);
      if (!plan || !price || !plan.is_purchasable ||
          productTypeNames.get(plan.product_type_id) !== "Advertisement") {
        continue;
      }
      if (plan.billing_model === "calendar_month") {
        if (plan.billing_period !== null || dimension.duration_days !== null) continue;
      } else if (plan.billing_model === "fixed_days") {
        if (plan.billing_period === null || dimension.duration_days !== plan.billing_period) continue;
      } else {
        continue;
      }

      const key = [
        position.page,
        position.position_type,
        position.strategy,
        position.ad_size,
        dimension.coverage,
        plan.id,
      ].join(":");
      const group = grouped.get(key);
      if (group) {
        group.positionIds.push(position.id);
        group.positionNumbers.push(position.position_number);
      } else {
        grouped.set(key, {
          positionIds: [position.id],
          positionNumbers: [position.position_number],
          position,
          dimension,
          plan,
          price,
        });
      }
    }
  }

  return [...grouped.values()].map((group) => {
    const positionIds = [...new Set(group.positionIds)].sort((a, b) => a - b);
    const position = group.position;
    if (position.ad_size === null) {
      throw new Error("Configured advertisement position has no image size.");
    }
    return {
      id: `${positionIds[0]}:${group.plan.id}:${group.dimension.coverage}`,
      positionId: positionIds[0],
      positionNumbers: [...new Set(group.positionNumbers)].sort((a, b) => a - b),
      page: position.page,
      positionType: position.position_type,
      strategy: position.strategy,
      adSize: position.ad_size,
      targetCoverage: group.dimension.coverage,
      planId: group.plan.id,
      planName: group.plan.name,
      billingModel: group.plan.billing_model,
      billingPeriod: group.plan.billing_period,
      priceCents: group.price.price_cents,
      annualPriceCents: group.plan.billing_model === "calendar_month"
        ? annualPrices[group.plan.id] ?? null
        : null,
    };
  }).sort((a, b) => customerAdOptionLabel(a).localeCompare(customerAdOptionLabel(b)));
}
