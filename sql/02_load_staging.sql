-- =============================================================================
-- 02_load_staging.sql
-- Chargement du CSV source dans la couche staging (full reload).
-- À exécuter avec psql DEPUIS LA RACINE DU PROJET (chemin relatif du \copy) :
--   psql -d ecom_analytics -v ON_ERROR_STOP=1 -f sql/02_load_staging.sql
-- =============================================================================

SET search_path TO analytics_ecommerce;

TRUNCATE stg_raw_orders RESTART IDENTITY;

\copy analytics_ecommerce.stg_raw_orders (transaction_no, order_date, product_no, product_name, unit_price, quantity, customer_no, country) FROM 'data/Sales Transaction v.4a.csv' WITH (FORMAT csv, HEADER true)

SELECT count(*) AS rows_loaded FROM stg_raw_orders;
