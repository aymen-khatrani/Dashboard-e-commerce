-- =============================================================================
-- 06_analytics_showcase.sql
-- Socle analytique : requêtes avancées démontrant CTE récursive et
-- window functions (ROW_NUMBER, RANK, NTILE, LAG, LEAD, SUM/AVG OVER).
-- Fichier de démonstration : chaque requête est autonome et exécutable seule.
-- =============================================================================

SET search_path TO analytics_ecommerce;

-- =============================================================================
-- Q1. CTE RÉCURSIVE — CA agrégé sur toute la hiérarchie de catégories.
--     cat_closure remonte chaque catégorie vers tous ses ancêtres : le CA d'une
--     feuille est ainsi compté dans sa catégorie ET dans sa catégorie parente.
-- =============================================================================

WITH RECURSIVE cat_closure AS (
    -- chaque catégorie est son propre "ancêtre" de profondeur 0
    SELECT category_id AS ancestor_id, category_id AS descendant_id, 0 AS depth
    FROM dim_category
    UNION ALL
    -- on remonte d'un cran vers le parent à chaque itération
    SELECT c.parent_category_id, cc.descendant_id, cc.depth + 1
    FROM cat_closure cc
    JOIN dim_category c ON c.category_id = cc.ancestor_id
    WHERE c.parent_category_id IS NOT NULL
),
revenue_by_leaf AS (
    SELECT p.category_id,
           sum(f.line_amount) AS gross_revenue,
           sum(f.quantity)    AS units
    FROM fact_orders f
    JOIN dim_product p USING (product_id)
    WHERE NOT f.is_cancelled
    GROUP BY p.category_id
)
SELECT CASE WHEN a.parent_category_id IS NULL
            THEN a.category_name
            ELSE '    └─ ' || a.category_name END        AS category,
       sum(r.gross_revenue)                              AS gross_revenue,
       sum(r.units)                                      AS units,
       round(100.0 * sum(r.gross_revenue)
             / sum(sum(r.gross_revenue) FILTER (WHERE a.parent_category_id IS NULL)) OVER (),
             1)                                          AS pct_of_total
FROM cat_closure cc
JOIN dim_category a         ON a.category_id      = cc.ancestor_id
LEFT JOIN dim_category par  ON par.category_id    = a.parent_category_id
JOIN revenue_by_leaf r      ON r.category_id      = cc.descendant_id
GROUP BY a.category_id, a.category_name, a.parent_category_id, par.category_name
ORDER BY coalesce(par.category_name, a.category_name),  -- regroupe parent + enfants
         a.parent_category_id IS NOT NULL,               -- parent d'abord
         sum(r.gross_revenue) DESC;

-- =============================================================================
-- Q2. ROW_NUMBER — top 3 produits par région (CA), avec part régionale
-- =============================================================================

WITH product_region AS (
    SELECT co.region,
           p.product_name,
           sum(f.line_amount) AS gross_revenue
    FROM fact_orders f
    JOIN dim_product p  USING (product_id)
    JOIN dim_country co USING (country_id)
    WHERE NOT f.is_cancelled
    GROUP BY co.region, p.product_name
),
ranked AS (
    SELECT region,
           product_name,
           gross_revenue,
           row_number() OVER (PARTITION BY region ORDER BY gross_revenue DESC) AS rn,
           round(100.0 * gross_revenue
                 / sum(gross_revenue) OVER (PARTITION BY region), 2)           AS pct_of_region
    FROM product_region
)
SELECT region, rn, product_name, gross_revenue, pct_of_region
FROM ranked
WHERE rn <= 3
ORDER BY region, rn;

-- =============================================================================
-- Q3. LAG / LEAD — rythme d'achat par client : intervalle entre commandes,
--     et date de commande suivante (vision rétention)
-- =============================================================================

WITH customer_orders AS (
    SELECT DISTINCT f.customer_id, f.transaction_no, f.order_date
    FROM fact_orders f
    WHERE NOT f.is_cancelled
),
sequenced AS (
    SELECT customer_id,
           transaction_no,
           order_date,
           lag(order_date)  OVER w AS prev_order_date,
           lead(order_date) OVER w AS next_order_date
    FROM customer_orders
    WINDOW w AS (PARTITION BY customer_id ORDER BY order_date, transaction_no)
)
SELECT cu.customer_no,
       count(*)                                          AS n_orders,
       min(s.order_date)                                 AS first_order,
       max(s.order_date)                                 AS last_order,
       round(avg(s.order_date - s.prev_order_date), 1)   AS avg_days_between_orders
FROM sequenced s
JOIN dim_customer cu USING (customer_id)
GROUP BY cu.customer_no
HAVING count(*) >= 10
ORDER BY avg_days_between_orders
LIMIT 15;

-- =============================================================================
-- Q4. NTILE — segmentation clients en quartiles de valeur (RFM simplifié) :
--     récence, fréquence, montant, et profil croisé
-- =============================================================================

WITH customer_value AS (
    SELECT f.customer_id,
           max(f.order_date)                  AS last_order,
           count(DISTINCT f.transaction_no)   AS frequency,
           sum(f.line_amount)                 AS monetary
    FROM fact_orders f
    WHERE NOT f.is_cancelled
    GROUP BY f.customer_id
),
scored AS (
    SELECT *,
           ntile(4) OVER (ORDER BY last_order)  AS recency_q,   -- 4 = le plus récent
           ntile(4) OVER (ORDER BY frequency)   AS frequency_q,
           ntile(4) OVER (ORDER BY monetary)    AS monetary_q
    FROM customer_value
)
SELECT recency_q,
       frequency_q,
       monetary_q,
       count(*)                       AS customers,
       round(avg(monetary), 0)        AS avg_revenue,
       round(avg(frequency), 1)       AS avg_orders
FROM scored
GROUP BY recency_q, frequency_q, monetary_q
ORDER BY recency_q DESC, frequency_q DESC, monetary_q DESC
LIMIT 10;

-- =============================================================================
-- Q5. SUM OVER + LAG — trajectoire mensuelle du CA : croissance MoM,
--     cumul annuel et contribution de chaque mois à l'année
-- =============================================================================

WITH monthly AS (
    SELECT date_trunc('month', order_date)::date AS month,
           sum(line_amount)                      AS gross_revenue,
           count(DISTINCT transaction_no)        AS n_orders
    FROM fact_orders
    WHERE NOT is_cancelled
    GROUP BY date_trunc('month', order_date)
)
SELECT month,
       n_orders,
       gross_revenue,
       round(100.0 * (gross_revenue - lag(gross_revenue) OVER w)
             / nullif(lag(gross_revenue) OVER w, 0), 1)             AS mom_growth_pct,
       sum(gross_revenue) OVER (PARTITION BY extract(year FROM month)
                                ORDER BY month)                     AS ytd_revenue,
       round(100.0 * gross_revenue
             / sum(gross_revenue) OVER (PARTITION BY extract(year FROM month)),
             1)                                                     AS pct_of_year
FROM monthly
WINDOW w AS (ORDER BY month)
ORDER BY month;
