-- =============================================================================
-- 08_test_quality.sql
-- Dossier de tests des contrôles qualité : injecte des anomalies volontaires
-- et vérifie le comportement attendu (rejet, journalisation, dédoublonnage).
-- Les lignes de test portent un transaction_no préfixé 'TEST' et sont
-- supprimées en fin de script ; les entrées de quality_issues sont conservées
-- (journal d'audit) mais marquées resolved.
--
--   psql -d ecom_analytics -v ON_ERROR_STOP=1 -f sql/08_test_quality.sql
-- =============================================================================

SET search_path TO analytics_ecommerce;

\echo '=== État initial du journal ==='
SELECT count(*) AS issues_before FROM quality_issues;

-- Identifiants de référence pour construire des lignes valides
SELECT product_id  AS pid  FROM dim_product  ORDER BY product_id  LIMIT 1 \gset
SELECT customer_id AS cid  FROM dim_customer ORDER BY customer_id LIMIT 1 \gset
SELECT country_id  AS coid FROM dim_country  ORDER BY country_id  LIMIT 1 \gset

-- =============================================================================
-- TEST 1 — BAD_UNIT_PRICE (règle BLOQUANTE) : prix à 0
-- Attendu : ligne REJETÉE (absente de fact_orders) + anomalie journalisée
-- =============================================================================
\echo ''
\echo '=== TEST 1: prix unitaire = 0 (bloquant) ==='

INSERT INTO fact_orders (transaction_no, order_date, product_id, customer_id,
                         country_id, quantity, unit_price, is_cancelled)
VALUES ('TEST-PRICE0', '2019-12-01', :pid, :cid, :coid, 10, 0.00, false);

SELECT count(*) = 0 AS ligne_bien_rejetee
FROM fact_orders WHERE transaction_no = 'TEST-PRICE0';

SELECT count(*) = 1 AS anomalie_bien_journalisee
FROM quality_issues
WHERE rule_code = 'BAD_UNIT_PRICE' AND record_key LIKE 'TEST-PRICE0%';

-- =============================================================================
-- TEST 2 — HUGE_QUANTITY (non bloquant) : quantité 5 000 > seuil 1 000
-- Attendu : ligne ACCEPTÉE + anomalie journalisée
-- =============================================================================
\echo ''
\echo '=== TEST 2: quantité 5000 (non bloquant) ==='

INSERT INTO fact_orders (transaction_no, order_date, product_id, customer_id,
                         country_id, quantity, unit_price, is_cancelled)
VALUES ('TEST-HUGEQTY', '2019-12-01', :pid, :cid, :coid, 5000, 9.99, false);

SELECT count(*) = 1 AS ligne_bien_inseree
FROM fact_orders WHERE transaction_no = 'TEST-HUGEQTY';

SELECT count(*) = 1 AS anomalie_bien_journalisee
FROM quality_issues
WHERE rule_code = 'HUGE_QUANTITY' AND record_key LIKE 'TEST-HUGEQTY%';

-- =============================================================================
-- TEST 3 — NEG_QUANTITY (non bloquant) : quantité négative SANS annulation
-- Attendu : ligne acceptée + anomalie journalisée
-- =============================================================================
\echo ''
\echo '=== TEST 3: quantité négative hors annulation ==='

INSERT INTO fact_orders (transaction_no, order_date, product_id, customer_id,
                         country_id, quantity, unit_price, is_cancelled)
VALUES ('TEST-NEGQTY', '2019-12-01', :pid, :cid, :coid, -5, 9.99, false);

SELECT count(*) = 1 AS anomalie_bien_journalisee
FROM quality_issues
WHERE rule_code = 'NEG_QUANTITY' AND record_key LIKE 'TEST-NEGQTY%';

-- =============================================================================
-- TEST 4 — DUP_INVOICE candidat (trigger) : même client/jour/produit/qté/prix,
-- transaction différente de TEST-HUGEQTY
-- Attendu : ligne acceptée + doublon candidat journalisé
-- =============================================================================
\echo ''
\echo '=== TEST 4: doublon de facture candidat ==='

INSERT INTO fact_orders (transaction_no, order_date, product_id, customer_id,
                         country_id, quantity, unit_price, is_cancelled)
VALUES ('TEST-DUP', '2019-12-01', :pid, :cid, :coid, 5000, 9.99, false);

SELECT count(*) = 1 AS doublon_bien_detecte
FROM quality_issues
WHERE rule_code = 'DUP_INVOICE' AND record_key LIKE 'TEST-DUP%';

-- =============================================================================
-- TEST 5 — NEG_STOCK (trigger statement-level) : sortie de stock massive
-- Attendu : 1 anomalie pour le produit, PAS de seconde alerte au mouvement
-- suivant (dédoublonnage tant que l'alerte est ouverte)
-- =============================================================================
\echo ''
\echo '=== TEST 5: stock négatif + dédoublonnage ==='

-- on choisit un produit à stock final largement positif pour un test propre
SELECT im.product_id AS stock_pid
FROM inventory_movements im
GROUP BY im.product_id
HAVING sum(im.quantity_delta) > 100
ORDER BY im.product_id LIMIT 1 \gset

INSERT INTO inventory_movements (product_id, movement_date, movement_type, quantity_delta, transaction_no)
VALUES (:stock_pid, '2019-12-09', 'adjustment', -1000000, 'TEST-NEGSTOCK');

SELECT count(*) = 1 AS alerte_creee
FROM quality_issues qi
JOIN dim_product p ON p.product_no = qi.record_key
WHERE qi.rule_code = 'NEG_STOCK' AND p.product_id = :stock_pid AND NOT qi.resolved;

-- second mouvement sur le même produit toujours négatif : pas de nouvelle alerte
INSERT INTO inventory_movements (product_id, movement_date, movement_type, quantity_delta, transaction_no)
VALUES (:stock_pid, '2019-12-09', 'adjustment', -1, 'TEST-NEGSTOCK');

SELECT count(*) = 1 AS pas_de_doublon_d_alerte
FROM quality_issues qi
JOIN dim_product p ON p.product_no = qi.record_key
WHERE qi.rule_code = 'NEG_STOCK' AND p.product_id = :stock_pid AND NOT qi.resolved;

-- =============================================================================
-- TEST 6 — Batch quotidien : dérives de CA + doublons ensemblistes.
-- Premier passage : détections sur tout l'historique. Second passage :
-- 0 nouvelle anomalie (idempotence).
-- =============================================================================
\echo ''
\echo '=== TEST 6: batch fn_daily_quality_batch (passage 1) ==='
SELECT * FROM fn_daily_quality_batch();

\echo '=== TEST 6: batch (passage 2 - idempotence attendue: 0 partout) ==='
SELECT * FROM fn_daily_quality_batch();

-- =============================================================================
-- Bilan et nettoyage
-- =============================================================================
\echo ''
\echo '=== Bilan du journal des anomalies ==='
SELECT qi.rule_code, qr.severity, count(*) AS issues
FROM quality_issues qi
JOIN quality_rules qr USING (rule_code)
GROUP BY qi.rule_code, qr.severity
ORDER BY count(*) DESC;

-- Nettoyage des données de test (le journal d'audit est conservé, marqué résolu)
DELETE FROM fact_orders          WHERE transaction_no LIKE 'TEST%';
DELETE FROM inventory_movements  WHERE transaction_no LIKE 'TEST%';

UPDATE quality_issues SET resolved = true
WHERE record_key LIKE 'TEST%'
   OR record_key IN (SELECT product_no FROM dim_product WHERE product_id = :stock_pid);

\echo 'Tests terminés, données de test nettoyées.'
