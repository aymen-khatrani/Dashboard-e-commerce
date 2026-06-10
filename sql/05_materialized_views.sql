-- =============================================================================
-- 05_materialized_views.sql
-- Couche reporting : 4 vues matérialisées + fonction de rafraîchissement.
-- Idempotent par DROP/CREATE (les définitions évoluent avec le projet).
--
-- Chaque MV porte un INDEX UNIQUE : prérequis de REFRESH ... CONCURRENTLY
-- (rafraîchissement sans verrou de lecture, utilisé par le batch planifié).
-- =============================================================================

SET search_path TO analytics_ecommerce;

-- =============================================================================
-- 1. mv_revenue_daily — CA journalier + fenêtres de pilotage
--    (LAG jour précédent, moyenne mobile 7 j, cumul annuel)
-- =============================================================================

DROP MATERIALIZED VIEW IF EXISTS mv_revenue_daily;

CREATE MATERIALIZED VIEW mv_revenue_daily AS
WITH daily AS (
    SELECT f.order_date,
           count(DISTINCT f.transaction_no) FILTER (WHERE NOT f.is_cancelled) AS n_transactions,
           count(*)        FILTER (WHERE NOT f.is_cancelled)                  AS n_lines,
           sum(f.quantity) FILTER (WHERE NOT f.is_cancelled)                  AS units_sold,
           coalesce(sum(f.line_amount) FILTER (WHERE NOT f.is_cancelled), 0)  AS gross_revenue,
           coalesce(-sum(f.line_amount) FILTER (WHERE f.is_cancelled), 0)     AS cancelled_amount
    FROM fact_orders f
    GROUP BY f.order_date
)
SELECT d.order_date,
       dd.year,
       dd.month,
       dd.week_of_year,
       dd.is_weekend,
       d.n_transactions,
       d.n_lines,
       d.units_sold,
       d.gross_revenue,
       d.cancelled_amount,
       d.gross_revenue - d.cancelled_amount                                   AS net_revenue,
       lag(d.gross_revenue)  OVER w_day                                       AS revenue_prev_day,
       round(100.0 * (d.gross_revenue - lag(d.gross_revenue) OVER w_day)
             / nullif(lag(d.gross_revenue) OVER w_day, 0), 1)                 AS pct_change_vs_prev_day,
       round(avg(d.gross_revenue) OVER (ORDER BY d.order_date
             ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2)                    AS moving_avg_7d,
       sum(d.gross_revenue) OVER (PARTITION BY dd.year ORDER BY d.order_date) AS revenue_ytd
FROM daily d
JOIN dim_date dd ON dd.date_id = d.order_date
WINDOW w_day AS (ORDER BY d.order_date)
WITH DATA;

CREATE UNIQUE INDEX ux_mv_revenue_daily ON mv_revenue_daily (order_date);

-- =============================================================================
-- 2. mv_revenue_by_customer — grain client x mois
--    (rang du client dans le mois, cumul de CA, mois actif précédent)
-- =============================================================================

DROP MATERIALIZED VIEW IF EXISTS mv_revenue_by_customer;

CREATE MATERIALIZED VIEW mv_revenue_by_customer AS
WITH monthly AS (
    SELECT f.customer_id,
           date_trunc('month', f.order_date)::date AS month,
           count(DISTINCT f.transaction_no)        AS n_orders,
           sum(f.quantity)                         AS units,
           sum(f.line_amount)                      AS gross_revenue
    FROM fact_orders f
    WHERE NOT f.is_cancelled
    GROUP BY f.customer_id, date_trunc('month', f.order_date)
)
SELECT m.customer_id,
       cu.customer_no,
       co.country_name,
       co.region,
       m.month,
       m.n_orders,
       m.units,
       m.gross_revenue,
       round(m.gross_revenue / m.n_orders, 2)                       AS avg_basket,
       rank() OVER (PARTITION BY m.month
                    ORDER BY m.gross_revenue DESC)                  AS revenue_rank_in_month,
       sum(m.gross_revenue) OVER w_cust                             AS cumulative_revenue,
       lag(m.month) OVER w_cust                                     AS prev_active_month
FROM monthly m
JOIN dim_customer cu ON cu.customer_id = m.customer_id
JOIN dim_country  co ON co.country_id  = cu.home_country_id
WINDOW w_cust AS (PARTITION BY m.customer_id ORDER BY m.month)
WITH DATA;

CREATE UNIQUE INDEX ux_mv_revenue_by_customer ON mv_revenue_by_customer (customer_id, month);

-- =============================================================================
-- 3. mv_revenue_by_product — grain produit x mois, avec hiérarchie de catégories
--    (rang dans la catégorie, part du CA de la catégorie)
-- =============================================================================

DROP MATERIALIZED VIEW IF EXISTS mv_revenue_by_product;

CREATE MATERIALIZED VIEW mv_revenue_by_product AS
WITH monthly AS (
    SELECT f.product_id,
           date_trunc('month', f.order_date)::date AS month,
           count(DISTINCT f.transaction_no)        AS n_orders,
           sum(f.quantity)                         AS units,
           sum(f.line_amount)                      AS gross_revenue
    FROM fact_orders f
    WHERE NOT f.is_cancelled
    GROUP BY f.product_id, date_trunc('month', f.order_date)
)
SELECT m.product_id,
       p.product_no,
       p.product_name,
       child.category_name                                          AS category,
       parent.category_name                                         AS parent_category,
       m.month,
       m.n_orders,
       m.units,
       m.gross_revenue,
       rank() OVER (PARTITION BY child.category_id, m.month
                    ORDER BY m.gross_revenue DESC)                  AS rank_in_category,
       round(100.0 * m.gross_revenue
             / nullif(sum(m.gross_revenue) OVER (PARTITION BY child.category_id, m.month), 0),
             1)                                                     AS pct_of_category
FROM monthly m
JOIN dim_product  p      ON p.product_id        = m.product_id
JOIN dim_category child  ON child.category_id   = p.category_id
JOIN dim_category parent ON parent.category_id  = child.parent_category_id
WITH DATA;

CREATE UNIQUE INDEX ux_mv_revenue_by_product ON mv_revenue_by_product (product_id, month);

-- =============================================================================
-- 4. mv_potential_anomalies — détection pré-agrégée, pilotée par quality_rules
--    (les seuils viennent de la table de config, jamais codés en dur).
--    Une ligne = une anomalie candidate ; le batch qualité (étape 4 du projet)
--    consommera cette MV pour alimenter quality_issues.
-- =============================================================================

DROP MATERIALIZED VIEW IF EXISTS mv_potential_anomalies;

CREATE MATERIALIZED VIEW mv_potential_anomalies AS
WITH cfg AS (
    SELECT rule_code, threshold FROM quality_rules WHERE enabled
),

-- a) Stock négatif : solde courant par produit (somme fenêtrée des deltas)
stock_running AS (
    SELECT product_id,
           movement_date,
           sum(quantity_delta) OVER (PARTITION BY product_id
                                     ORDER BY movement_date)  AS running_stock
    FROM (
        SELECT product_id, movement_date, sum(quantity_delta) AS quantity_delta
        FROM inventory_movements
        GROUP BY product_id, movement_date
    ) day_mov
),
neg_stock AS (
    SELECT 'NEG_STOCK'::text                       AS rule_code,
           'product'::text                         AS entity_type,
           p.product_no                            AS entity_key,
           min(s.movement_date)                    AS anomaly_date,
           min(s.running_stock)::numeric           AS metric_value,
           jsonb_build_object('product_name', p.product_name,
                              'worst_stock',  min(s.running_stock)) AS details
    FROM stock_running s
    JOIN dim_product p USING (product_id)
    WHERE s.running_stock < 0
    GROUP BY p.product_no, p.product_name
),

-- b) Doublons de facture : même client, même jour, même montant total,
--    transactions distinctes
dup_invoice AS (
    SELECT 'DUP_INVOICE',
           'customer_day_amount',
           cu.customer_no || '|' || t.order_date || '|' || t.total_amount,
           t.order_date,
           count(*)::numeric,
           jsonb_build_object('customer_no',   cu.customer_no,
                              'total_amount',  t.total_amount,
                              'transactions',  array_agg(t.transaction_no ORDER BY t.transaction_no))
    FROM (
        SELECT transaction_no, customer_id, order_date,
               sum(line_amount) AS total_amount
        FROM fact_orders
        WHERE NOT is_cancelled
        GROUP BY transaction_no, customer_id, order_date
    ) t
    JOIN dim_customer cu USING (customer_id)
    GROUP BY cu.customer_no, t.order_date, t.total_amount
    HAVING count(*) > 1
),

-- c) Dérive du CA journalier vs moyenne mobile des 7 jours PRÉCÉDENTS
daily_rev AS (
    SELECT order_date,
           sum(line_amount) AS gross_revenue
    FROM fact_orders
    WHERE NOT is_cancelled
    GROUP BY order_date
),
drift AS (
    SELECT 'REVENUE_DRIFT_D',
           'date',
           d.order_date::text,
           d.order_date,
           round(100.0 * (d.gross_revenue - d.ma7_prev) / nullif(d.ma7_prev, 0), 1),
           jsonb_build_object('gross_revenue', d.gross_revenue,
                              'moving_avg_7d_prev', round(d.ma7_prev, 2),
                              'threshold_pct', c.threshold)
    FROM (
        SELECT order_date,
               gross_revenue,
               avg(gross_revenue) OVER (ORDER BY order_date
                                        ROWS BETWEEN 7 PRECEDING AND 1 PRECEDING) AS ma7_prev
        FROM daily_rev
    ) d
    JOIN cfg c ON c.rule_code = 'REVENUE_DRIFT_D'
    WHERE d.ma7_prev IS NOT NULL
      AND abs(100.0 * (d.gross_revenue - d.ma7_prev) / nullif(d.ma7_prev, 0)) > c.threshold
),

-- d) Quantité anormalement élevée sur une ligne de commande
huge_qty AS (
    SELECT 'HUGE_QUANTITY',
           'order_line',
           f.order_line_id::text,
           f.order_date,
           f.quantity::numeric,
           jsonb_build_object('transaction_no', f.transaction_no,
                              'product_no', p.product_no,
                              'quantity', f.quantity,
                              'threshold', c.threshold)
    FROM fact_orders f
    JOIN dim_product p USING (product_id)
    JOIN cfg c ON c.rule_code = 'HUGE_QUANTITY'
    WHERE NOT f.is_cancelled
      AND f.quantity > c.threshold
),

-- e) Prix unitaire nul ou négatif
bad_price AS (
    SELECT 'BAD_UNIT_PRICE',
           'order_line',
           f.order_line_id::text,
           f.order_date,
           f.unit_price,
           jsonb_build_object('transaction_no', f.transaction_no,
                              'product_no', p.product_no,
                              'unit_price', f.unit_price)
    FROM fact_orders f
    JOIN dim_product p USING (product_id)
    JOIN cfg c ON c.rule_code = 'BAD_UNIT_PRICE'
    WHERE f.unit_price <= 0
)

SELECT * FROM neg_stock
UNION ALL SELECT * FROM dup_invoice
UNION ALL SELECT * FROM drift
UNION ALL SELECT * FROM huge_qty
UNION ALL SELECT * FROM bad_price
WITH DATA;

CREATE UNIQUE INDEX ux_mv_potential_anomalies
    ON mv_potential_anomalies (rule_code, entity_key);

-- =============================================================================
-- 5. Rafraîchissement
--
-- fn_refresh_reporting_views() : rafraîchit les 4 MV et renvoie la durée de
-- chacune. REFRESH ... CONCURRENTLY est interdit dans une fonction (bloc de
-- transaction) : cette fonction fait donc un refresh classique (verrou court).
-- Pour un refresh sans interruption de lecture en production, utiliser le
-- script scripts/refresh_views.sh (cron) ou pg_cron :
--
--   SELECT cron.schedule('refresh-reporting', '0 6 * * *',
--     $$REFRESH MATERIALIZED VIEW CONCURRENTLY analytics_ecommerce.mv_revenue_daily$$);
--   (idem pour les 3 autres MV)
-- =============================================================================

CREATE OR REPLACE FUNCTION fn_refresh_reporting_views()
RETURNS TABLE (view_name text, refresh_duration interval)
LANGUAGE plpgsql
AS $$
DECLARE
    v   text;
    t0  timestamptz;
BEGIN
    FOREACH v IN ARRAY ARRAY['mv_revenue_daily',
                             'mv_revenue_by_customer',
                             'mv_revenue_by_product',
                             'mv_potential_anomalies']
    LOOP
        t0 := clock_timestamp();
        EXECUTE format('REFRESH MATERIALIZED VIEW analytics_ecommerce.%I', v);
        view_name        := v;
        refresh_duration := clock_timestamp() - t0;
        RETURN NEXT;
    END LOOP;
END;
$$;

-- =============================================================================
-- Contrôles post-création
-- =============================================================================

SELECT 'mv_revenue_daily'       AS mv, count(*) FROM mv_revenue_daily
UNION ALL SELECT 'mv_revenue_by_customer', count(*) FROM mv_revenue_by_customer
UNION ALL SELECT 'mv_revenue_by_product',  count(*) FROM mv_revenue_by_product
UNION ALL SELECT 'mv_potential_anomalies', count(*) FROM mv_potential_anomalies
ORDER BY 1;

SELECT rule_code, count(*) AS candidates
FROM mv_potential_anomalies
GROUP BY rule_code
ORDER BY 2 DESC;
