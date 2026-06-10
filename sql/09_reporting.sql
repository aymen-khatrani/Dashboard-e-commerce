-- =============================================================================
-- 09_reporting.sql
-- Pack de reporting : les requêtes types du quotidien d'un analyste.
-- Elles s'appuient en priorité sur les vues matérialisées (réponse
-- instantanée) plutôt que sur la table de faits — c'est tout l'intérêt
-- de la couche mv_* rafraîchie par batch.
-- Chaque requête est autonome et exécutable seule.
-- =============================================================================

SET search_path TO analytics_ecommerce;

-- =============================================================================
-- R1. CA journalier des 14 derniers jours d'activité, avec tendance
--     (lecture directe de mv_revenue_daily, zéro agrégation à la volée)
-- =============================================================================

SELECT order_date,
       n_transactions,
       gross_revenue,
       net_revenue,
       pct_change_vs_prev_day,
       moving_avg_7d
FROM mv_revenue_daily
ORDER BY order_date DESC
LIMIT 14;

-- =============================================================================
-- R2. CA hebdomadaire (semaine ISO) avec croissance semaine sur semaine
-- =============================================================================

SELECT year,
       week_of_year,
       min(order_date)                                   AS week_start,
       sum(gross_revenue)                                AS gross_revenue,
       sum(n_transactions)                               AS n_transactions,
       round(100.0 * (sum(gross_revenue) - lag(sum(gross_revenue)) OVER w)
             / nullif(lag(sum(gross_revenue)) OVER w, 0), 1) AS wow_growth_pct
FROM mv_revenue_daily
GROUP BY year, week_of_year
WINDOW w AS (ORDER BY year, week_of_year)
ORDER BY year DESC, week_of_year DESC
LIMIT 12;

-- =============================================================================
-- R3. CA mensuel : croissance, cumul annuel (depuis mv_revenue_daily)
-- =============================================================================

SELECT year,
       month,
       sum(gross_revenue)                                    AS gross_revenue,
       sum(cancelled_amount)                                 AS cancelled_amount,
       round(100.0 * sum(cancelled_amount)
             / nullif(sum(gross_revenue), 0), 1)             AS cancel_rate_pct,
       max(revenue_ytd)                                      AS ytd_revenue
FROM mv_revenue_daily
GROUP BY year, month
ORDER BY year, month;

-- =============================================================================
-- R4. Top 10 produits sur la période (cumul de mv_revenue_by_product)
-- =============================================================================

SELECT product_no,
       product_name,
       parent_category,
       category,
       sum(units)          AS units,
       sum(gross_revenue)  AS gross_revenue,
       round(100.0 * sum(gross_revenue)
             / sum(sum(gross_revenue)) OVER (), 2) AS pct_of_total
FROM mv_revenue_by_product
GROUP BY product_no, product_name, parent_category, category
ORDER BY gross_revenue DESC
LIMIT 10;

-- =============================================================================
-- R5. Top 10 clients : CA, panier moyen, fréquence, ancienneté
-- =============================================================================

SELECT c.customer_no,
       c.country_name,
       sum(c.n_orders)                                   AS total_orders,
       sum(c.gross_revenue)                              AS gross_revenue,
       round(sum(c.gross_revenue) / sum(c.n_orders), 2)  AS avg_basket,
       count(*)                                          AS active_months,
       min(c.month)                                      AS first_month,
       max(c.month)                                      AS last_month
FROM mv_revenue_by_customer c
GROUP BY c.customer_no, c.country_name
ORDER BY gross_revenue DESC
LIMIT 10;

-- =============================================================================
-- R6. Drill-down géographique : région -> pays en une requête (GROUPING SETS).
--     grouping() distingue les lignes de sous-total des lignes de détail.
-- =============================================================================

SELECT CASE WHEN grouping(co.country_name) = 1
            THEN co.region || ' — TOTAL'
            ELSE '    ' || co.country_name END   AS geography,
       count(DISTINCT f.transaction_no)          AS n_transactions,
       sum(f.line_amount)                        AS gross_revenue,
       round(100.0 * sum(f.line_amount)
             / sum(sum(f.line_amount)) OVER (PARTITION BY grouping(co.country_name)),
             2)                                  AS pct_of_total
FROM fact_orders f
JOIN dim_country co USING (country_id)
WHERE NOT f.is_cancelled
GROUP BY GROUPING SETS ((co.region), (co.region, co.country_name))
ORDER BY co.region,
         grouping(co.country_name) DESC,
         sum(f.line_amount) DESC;

-- =============================================================================
-- R7. Panier moyen et fréquence d'achat — vue d'ensemble par mois
-- =============================================================================

SELECT month,
       count(DISTINCT customer_id)                       AS active_customers,
       sum(n_orders)                                     AS orders,
       round(sum(gross_revenue) / sum(n_orders), 2)      AS avg_basket,
       round(sum(n_orders)::numeric
             / count(DISTINCT customer_id), 2)           AS orders_per_customer
FROM mv_revenue_by_customer
GROUP BY month
ORDER BY month;

-- =============================================================================
-- R8. Drill-down catégorie : pour chaque catégorie parente, sa meilleure
--     sous-catégorie et le produit n°1 de celle-ci (LATERAL)
-- =============================================================================

WITH category_revenue AS (
    SELECT parent_category,
           category,
           sum(gross_revenue) AS gross_revenue
    FROM mv_revenue_by_product
    GROUP BY parent_category, category
),
best_subcategory AS (
    SELECT DISTINCT ON (parent_category)
           parent_category, category, gross_revenue
    FROM category_revenue
    ORDER BY parent_category, gross_revenue DESC
)
SELECT b.parent_category,
       b.category                AS best_subcategory,
       b.gross_revenue           AS subcategory_revenue,
       top_p.product_name        AS top_product,
       top_p.product_revenue
FROM best_subcategory b
CROSS JOIN LATERAL (
    SELECT p.product_name,
           sum(p.gross_revenue) AS product_revenue
    FROM mv_revenue_by_product p
    WHERE p.category = b.category
    GROUP BY p.product_name
    ORDER BY product_revenue DESC
    LIMIT 1
) top_p
ORDER BY b.gross_revenue DESC;

-- =============================================================================
-- R9. Tableau de bord qualité : anomalies ouvertes par règle et sévérité,
--     avec la plus récente (consommation directe de quality_issues)
-- =============================================================================

SELECT qi.rule_code,
       qr.severity,
       qr.is_blocking,
       count(*)                          AS open_issues,
       max(qi.detected_at)::timestamp(0) AS last_detection
FROM quality_issues qi
JOIN quality_rules qr USING (rule_code)
WHERE NOT qi.resolved
GROUP BY qi.rule_code, qr.severity, qr.is_blocking
ORDER BY qr.severity = 'critical' DESC, count(*) DESC;
