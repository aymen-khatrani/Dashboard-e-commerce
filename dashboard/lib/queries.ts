import { sql } from "./db";

// Toutes les requêtes sont en LECTURE SEULE et schéma-qualifiées
// (analytics_ecommerce) — pas de search_path, compatible pooler Neon.

export type Kpis = {
  gross_revenue: number;
  transactions: number;
  open_issues: number;
  products: number;
  customers: number;
};

export async function getKpis(): Promise<Kpis> {
  const [row] = await sql<Kpis[]>`
    SELECT
      (SELECT sum(gross_revenue)::float8  FROM analytics_ecommerce.mv_revenue_daily)  AS gross_revenue,
      (SELECT sum(n_transactions)::float8 FROM analytics_ecommerce.mv_revenue_daily)  AS transactions,
      (SELECT count(*)::float8 FROM analytics_ecommerce.quality_issues
        WHERE NOT resolved)                                                            AS open_issues,
      (SELECT count(*)::float8 FROM analytics_ecommerce.dim_product)                   AS products,
      (SELECT count(*)::float8 FROM analytics_ecommerce.dim_customer)                  AS customers`;
  return row;
}

export type DailyRevenue = {
  date: string;
  gross: number;
  ma7: number | null;
  transactions: number;
};

export async function getDailyRevenue(): Promise<DailyRevenue[]> {
  return await sql<DailyRevenue[]>`
    SELECT order_date::text        AS date,
           gross_revenue::float8   AS gross,
           moving_avg_7d::float8   AS ma7,
           n_transactions::float8  AS transactions
    FROM analytics_ecommerce.mv_revenue_daily
    ORDER BY order_date`;
}

export type MonthlyRevenue = {
  month: string;
  gross: number;
  cancelled: number;
  transactions: number;
  cancel_rate: number | null;
  mom_pct: number | null;
};

export async function getMonthlyRevenue(): Promise<MonthlyRevenue[]> {
  return await sql<MonthlyRevenue[]>`
    WITH m AS (
      SELECT make_date(year, month, 1)         AS month,
             sum(gross_revenue)                AS gross,
             sum(cancelled_amount)             AS cancelled,
             sum(n_transactions)               AS transactions
      FROM analytics_ecommerce.mv_revenue_daily
      GROUP BY year, month
    )
    SELECT month::text,
           gross::float8,
           cancelled::float8,
           transactions::float8,
           round(100.0 * cancelled / nullif(gross, 0), 1)::float8 AS cancel_rate,
           round(100.0 * (gross - lag(gross) OVER (ORDER BY month))
                 / nullif(lag(gross) OVER (ORDER BY month), 0), 1)::float8 AS mom_pct
    FROM m
    ORDER BY month`;
}

export type CountryRevenue = {
  region: string;
  country: string;
  transactions: number;
  revenue: number;
};

export async function getRevenueByCountry(): Promise<CountryRevenue[]> {
  return await sql<CountryRevenue[]>`
    SELECT co.region,
           co.country_name                        AS country,
           count(DISTINCT f.transaction_no)::float8 AS transactions,
           sum(f.line_amount)::float8               AS revenue
    FROM analytics_ecommerce.fact_orders f
    JOIN analytics_ecommerce.dim_country co USING (country_id)
    WHERE NOT f.is_cancelled
    GROUP BY co.region, co.country_name
    ORDER BY revenue DESC`;
}

export type TopProduct = {
  product_no: string;
  product_name: string;
  category: string;
  parent_category: string;
  units: number;
  orders: number;
  revenue: number;
};

const PRODUCT_SORTS = { revenue: "revenue", units: "units", orders: "orders" } as const;
export type ProductSort = keyof typeof PRODUCT_SORTS;

export async function getTopProducts(
  parentCategory?: string,
  sort: ProductSort = "revenue",
): Promise<TopProduct[]> {
  const sortCol = PRODUCT_SORTS[sort] ?? "revenue";
  return await sql<TopProduct[]>`
    SELECT product_no,
           product_name,
           category,
           parent_category,
           sum(units)::float8         AS units,
           sum(n_orders)::float8      AS orders,
           sum(gross_revenue)::float8 AS revenue
    FROM analytics_ecommerce.mv_revenue_by_product
    WHERE ${parentCategory ? sql`parent_category = ${parentCategory}` : sql`true`}
    GROUP BY product_no, product_name, category, parent_category
    ORDER BY ${sql(sortCol)} DESC
    LIMIT 50`;
}

export async function getParentCategories(): Promise<string[]> {
  const rows = await sql<{ parent_category: string }[]>`
    SELECT DISTINCT parent_category
    FROM analytics_ecommerce.mv_revenue_by_product
    ORDER BY parent_category`;
  return rows.map((r) => r.parent_category);
}

export type TopCustomer = {
  customer_no: string;
  country: string;
  region: string;
  orders: number;
  revenue: number;
  avg_basket: number;
  active_months: number;
};

const CUSTOMER_SORTS = {
  revenue: "revenue",
  orders: "orders",
  avg_basket: "avg_basket",
  active_months: "active_months",
} as const;
export type CustomerSort = keyof typeof CUSTOMER_SORTS;

export async function getTopCustomers(sort: CustomerSort = "revenue"): Promise<TopCustomer[]> {
  const sortCol = CUSTOMER_SORTS[sort] ?? "revenue";
  return await sql<TopCustomer[]>`
    SELECT customer_no,
           country_name                                  AS country,
           region,
           sum(n_orders)::float8                         AS orders,
           sum(gross_revenue)::float8                    AS revenue,
           (sum(gross_revenue) / sum(n_orders))::float8  AS avg_basket,
           count(*)::float8                              AS active_months
    FROM analytics_ecommerce.mv_revenue_by_customer
    GROUP BY customer_no, country_name, region
    ORDER BY ${sql(sortCol)} DESC
    LIMIT 50`;
}

export type QualityRule = {
  rule_code: string;
  description: string;
  severity: "info" | "warning" | "critical";
  threshold: number | null;
  is_blocking: boolean;
  enabled: boolean;
  open_issues: number;
};

export async function getQualityRules(): Promise<QualityRule[]> {
  return await sql<QualityRule[]>`
    SELECT qr.rule_code,
           qr.description,
           qr.severity,
           qr.threshold::float8,
           qr.is_blocking,
           qr.enabled,
           count(qi.issue_id) FILTER (WHERE NOT qi.resolved)::float8 AS open_issues
    FROM analytics_ecommerce.quality_rules qr
    LEFT JOIN analytics_ecommerce.quality_issues qi USING (rule_code)
    GROUP BY qr.rule_code, qr.description, qr.severity, qr.threshold,
             qr.is_blocking, qr.enabled
    ORDER BY open_issues DESC, qr.rule_code`;
}

export type QualityIssue = {
  issue_id: number;
  detected_at: string;
  rule_code: string;
  severity: "info" | "warning" | "critical";
  source_table: string;
  record_key: string | null;
  details: Record<string, unknown> | null;
};

export async function getOpenIssues(ruleCode?: string): Promise<QualityIssue[]> {
  return await sql<QualityIssue[]>`
    SELECT qi.issue_id::float8,
           qi.detected_at::text,
           qi.rule_code,
           qr.severity,
           qi.source_table,
           qi.record_key,
           qi.details
    FROM analytics_ecommerce.quality_issues qi
    JOIN analytics_ecommerce.quality_rules qr USING (rule_code)
    WHERE NOT qi.resolved
      AND ${ruleCode ? sql`qi.rule_code = ${ruleCode}` : sql`true`}
    ORDER BY qi.detected_at DESC, qi.issue_id DESC
    LIMIT 100`;
}
