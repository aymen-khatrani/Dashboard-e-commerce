-- =============================================================================
-- 04_generate_inventory.sql
-- Génération synthétique des mouvements de stock, dérivés des ventes réelles.
-- Reproductible (setseed). Full rebuild idempotent.
--
-- Logique :
--   - initial_stock (30/11/2018) : 25 % du volume net vendu sur la période
--   - purchase_in   : réassort mensuel = ventes du mois * facteur de couverture
--   - sale_out      : sorties réelles, agrégées par produit x jour (hors annulations)
--   - return_in     : retours réels = lignes annulées (quantités repositivées)
--
-- ANOMALIES VOLONTAIRES : ~5 % des produits ont un facteur de couverture de 0.70
-- (sous-réassort) afin de produire des stocks négatifs que les contrôles qualité
-- (règle NEG_STOCK) devront détecter. Les autres produits sont couverts à 1.05.
-- =============================================================================

SET search_path TO analytics_ecommerce;

BEGIN;

TRUNCATE inventory_movements RESTART IDENTITY;

-- Rebuild historique : trigger NEG_STOCK (script 07) désactivé, l'audit de
-- l'historique est assuré par mv_potential_anomalies et le batch.
ALTER TABLE inventory_movements DISABLE TRIGGER USER;

SELECT setseed(0.42);

-- Facteur de couverture par produit (table temporaire, vie = transaction)
CREATE TEMP TABLE tmp_coverage ON COMMIT DROP AS
SELECT product_id,
       CASE WHEN random() < 0.05 THEN 0.70 ELSE 1.05 END AS coverage_factor
FROM dim_product;

-- 1. Stock initial au 30/11/2018 (la période de ventes démarre le 01/12/2018)
INSERT INTO inventory_movements (product_id, movement_date, movement_type, quantity_delta)
SELECT f.product_id,
       date '2018-11-30',
       'initial_stock',
       ceil(sum(f.quantity) * 0.25)::int
FROM fact_orders f
WHERE NOT f.is_cancelled
GROUP BY f.product_id
HAVING sum(f.quantity) > 0;

-- 2. Réassorts mensuels (1er du mois) = ventes nettes du mois * couverture
INSERT INTO inventory_movements (product_id, movement_date, movement_type, quantity_delta)
SELECT f.product_id,
       date_trunc('month', f.order_date)::date,
       'purchase_in',
       ceil(sum(f.quantity) * c.coverage_factor)::int
FROM fact_orders f
JOIN tmp_coverage c USING (product_id)
WHERE NOT f.is_cancelled
GROUP BY f.product_id, date_trunc('month', f.order_date), c.coverage_factor
HAVING sum(f.quantity) > 0;

-- 3. Sorties de stock = ventes réelles agrégées par produit x jour
INSERT INTO inventory_movements (product_id, movement_date, movement_type, quantity_delta)
SELECT f.product_id,
       f.order_date,
       'sale_out',
       -sum(f.quantity)
FROM fact_orders f
WHERE NOT f.is_cancelled
GROUP BY f.product_id, f.order_date
HAVING sum(f.quantity) <> 0;

-- 4. Retours = lignes annulées (quantités négatives dans les faits, repositivées)
INSERT INTO inventory_movements (product_id, movement_date, movement_type, quantity_delta)
SELECT f.product_id,
       f.order_date,
       'return_in',
       -sum(f.quantity)            -- quantités annulées négatives => delta positif
FROM fact_orders f
WHERE f.is_cancelled
GROUP BY f.product_id, f.order_date
HAVING sum(f.quantity) < 0;

ALTER TABLE inventory_movements ENABLE TRIGGER USER;

COMMIT;

-- =============================================================================
-- Contrôles post-génération
-- =============================================================================

SELECT movement_type,
       count(*)            AS movements,
       sum(quantity_delta) AS net_quantity
FROM inventory_movements
GROUP BY movement_type
ORDER BY movement_type;

-- Produits finissant en stock négatif (anomalies attendues : ~5 % des produits)
SELECT count(*) AS products_with_negative_final_stock
FROM (
    SELECT product_id
    FROM inventory_movements
    GROUP BY product_id
    HAVING sum(quantity_delta) < 0
) neg;
