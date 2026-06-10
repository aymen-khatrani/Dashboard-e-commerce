-- =============================================================================
-- 03_transform_star.sql
-- ETL staging -> modèle en étoile. Full rebuild idempotent :
-- les tables cibles sont tronquées puis reconstruites depuis stg_raw_orders.
-- Le journal quality_issues n'est jamais tronqué (historique d'audit).
-- =============================================================================

SET search_path TO analytics_ecommerce;

BEGIN;

TRUNCATE fact_orders, inventory_movements,
         dim_product, dim_customer, dim_country, dim_category
         RESTART IDENTITY CASCADE;

-- =============================================================================
-- 1. dim_category — hiérarchie synthétique à 2 niveaux (le CSV n'a pas de
--    catégories). Les feuilles sont affectées aux produits par mots-clés.
-- =============================================================================

INSERT INTO dim_category (category_name, parent_category_id) VALUES
    ('Home & Living',        NULL),
    ('Kitchen & Dining',     NULL),
    ('Christmas & Seasonal', NULL),
    ('Bags & Accessories',   NULL),
    ('Stationery & Crafts',  NULL),
    ('Kids & Toys',          NULL),
    ('Garden & Outdoor',     NULL),
    ('Other',                NULL);

INSERT INTO dim_category (category_name, parent_category_id)
SELECT child, c.category_id
FROM (VALUES
    ('Candles & Holders',         'Home & Living'),
    ('Storage & Boxes',           'Home & Living'),
    ('Home Decoration',           'Home & Living'),
    ('Mugs & Teaware',            'Kitchen & Dining'),
    ('Bakeware & Tableware',      'Kitchen & Dining'),
    ('Lunch & Picnic',            'Kitchen & Dining'),
    ('Christmas',                 'Christmas & Seasonal'),
    ('Other Seasonal',            'Christmas & Seasonal'),
    ('Bags',                      'Bags & Accessories'),
    ('Jewellery & Accessories',   'Bags & Accessories'),
    ('Stationery',                'Stationery & Crafts'),
    ('Crafts & Sewing',           'Stationery & Crafts'),
    ('Toys & Games',              'Kids & Toys'),
    ('Garden',                    'Garden & Outdoor'),
    ('Uncategorised',             'Other')
) AS v (child, parent)
JOIN dim_category c ON c.category_name = v.parent;

-- Affectation par mots-clés sur le nom produit (ordre = priorité).
CREATE OR REPLACE FUNCTION fn_categorize_product(p_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN upper(p_name) ~ 'CHRISTMAS|XMAS|ADVENT|SANTA|REINDEER|NATIVITY'        THEN 'Christmas'
        WHEN upper(p_name) ~ 'EASTER|VALENTINE|HALLOWEEN|PARTY|BALLOON|GARLAND'     THEN 'Other Seasonal'
        WHEN upper(p_name) ~ 'CANDLE|T-LIGHT|TEALIGHT|INCENSE|OIL BURNER|LANTERN'   THEN 'Candles & Holders'
        WHEN upper(p_name) ~ '\mBOX(ES)?\M|\mTINS?\M|CRATE|STORAGE|BASKET|\mJARS?\M|DRAWER|CABINET|SHELF' THEN 'Storage & Boxes'
        WHEN upper(p_name) ~ 'MUG|TEACUP|TEAPOT|CUP AND SAUCER|COFFEE|EGG CUP'      THEN 'Mugs & Teaware'
        WHEN upper(p_name) ~ 'BAKING|CAKE|RECIPE|BOWL|PLATE|TRAY|CUTLERY|NAPKIN|TEA TOWEL|CHOPSTICK|\mPANS?\M|SAUCER|\mDISH|SPOON|APRON|EGG WARMER' THEN 'Bakeware & Tableware'
        WHEN upper(p_name) ~ 'LUNCH|PICNIC|BOTTLE|FLASK'                            THEN 'Lunch & Picnic'
        WHEN upper(p_name) ~ '\mBAGS?\M|TOTE|PURSE|WALLET|RUCKSACK|PASSPORT'        THEN 'Bags'
        WHEN upper(p_name) ~ 'NECKLACE|BRACELET|EARRING|BROOCH|HAIR ?(CLIP|BAND|SLIDE)|JEWEL|CHARM|KEYRING|KEY FOB' THEN 'Jewellery & Accessories'
        WHEN upper(p_name) ~ 'NOTEBOOK|PENCIL|\mPENS?\M|PAPER|\mCARDS?\M|CHALKBOARD|JOURNAL|STICKER|\mWRAP\M|GIFT WRAP|\mBOOK|ENVELOPE|CRAYON' THEN 'Stationery'
        WHEN upper(p_name) ~ 'KNITTING|SEWING|RIBBON|CRAFT|FELT|TAPE MEASURE|BEADS' THEN 'Crafts & Sewing'
        WHEN upper(p_name) ~ '\mTOYS?\M|GAME|PLAYHOUSE|DOLL|SPACEBOY|JIGSAW|PUZZLE|SKITTLES|LUDO|PUPPET|ROCKING HORSE|WINDMILL|DRAWING SLATE|HARMONICA' THEN 'Toys & Games'
        WHEN upper(p_name) ~ 'GARDEN|\mPLANT|WATERING|PARASOL|\mBIRD|\mHERB|FLOWER|TRELLIS' THEN 'Garden'
        WHEN upper(p_name) ~ 'FRAME|\mSIGN\M|ORNAMENT|DECORATION|HEART|HANGING|MIRROR|CUSHION|DOORMAT|CLOCK|BUNTING|WALL ART|HANGER|\mHOOKS?\M|\mMATS?\M|\mRUGS?\M|\mBINS?\M|LETTERS|DOORSTOP|DRAWER KNOB|PHOTO' THEN 'Home Decoration'
        ELSE 'Uncategorised'
    END;
$$;

-- =============================================================================
-- 2. dim_country — région dérivée du pays (UK isolé : ~90 % du CA)
-- =============================================================================

INSERT INTO dim_country (country_name, region)
SELECT DISTINCT
    country,
    CASE
        WHEN country = 'United Kingdom' THEN 'United Kingdom'
        WHEN country IN ('Germany','France','EIRE','Spain','Netherlands','Belgium',
                         'Switzerland','Portugal','Norway','Italy','Channel Islands',
                         'Finland','Cyprus','Sweden','Austria','Denmark','Poland',
                         'Iceland','Greece','Malta','European Community','Lithuania',
                         'Czech Republic')                                   THEN 'Europe'
        WHEN country IN ('Japan','Hong Kong','Singapore','Israel','Lebanon',
                         'United Arab Emirates','Bahrain','Saudi Arabia')    THEN 'Asia & Middle East'
        WHEN country IN ('USA','Canada','Brazil')                            THEN 'Americas'
        WHEN country IN ('Australia','New Zealand')                          THEN 'Oceania'
        WHEN country IN ('RSA','Nigeria')                                    THEN 'Africa'
        ELSE 'Other'
    END
FROM stg_raw_orders
WHERE country IS NOT NULL;

-- =============================================================================
-- 3. dim_product
-- =============================================================================

INSERT INTO dim_product (product_no, product_name, category_id)
SELECT t.product_no,
       t.product_name,
       c.category_id
FROM (
    SELECT product_no, min(product_name) AS product_name
    FROM stg_raw_orders
    GROUP BY product_no
) t
JOIN dim_category c ON c.category_name = fn_categorize_product(t.product_name);

-- =============================================================================
-- 4. dim_customer — pays principal = pays le plus fréquent du client
-- =============================================================================

INSERT INTO dim_customer (customer_no, home_country_id, first_order_date, last_order_date)
SELECT DISTINCT ON (s.customer_no)
       s.customer_no,
       co.country_id,
       min(to_date(s.order_date, 'FMMM/FMDD/YYYY')) OVER (PARTITION BY s.customer_no),
       max(to_date(s.order_date, 'FMMM/FMDD/YYYY')) OVER (PARTITION BY s.customer_no)
FROM (
    SELECT customer_no, country, order_date,
           count(*) OVER (PARTITION BY customer_no, country) AS country_freq
    FROM stg_raw_orders
) s
JOIN dim_country co ON co.country_name = s.country
ORDER BY s.customer_no, s.country_freq DESC;

-- =============================================================================
-- 5. fact_orders — grain ligne de commande.
--    Les doublons exacts (même transaction, même produit) sont agrégés :
--    quantité sommée, prix moyen. Annulation = TransactionNo préfixé 'C'.
-- =============================================================================

-- Rebuild historique : les triggers qualité (script 07) sont désactivés,
-- l'audit de l'historique est assuré par mv_potential_anomalies et le batch.
ALTER TABLE fact_orders DISABLE TRIGGER USER;

INSERT INTO fact_orders (transaction_no, order_date, product_id, customer_id,
                         country_id, quantity, unit_price, is_cancelled)
SELECT s.transaction_no,
       to_date(s.order_date, 'FMMM/FMDD/YYYY'),
       p.product_id,
       cu.customer_id,
       co.country_id,
       sum(s.quantity::int),
       round(avg(s.unit_price::numeric), 2),
       s.transaction_no LIKE 'C%'
FROM stg_raw_orders s
JOIN dim_product  p  ON p.product_no    = s.product_no
JOIN dim_customer cu ON cu.customer_no  = s.customer_no
JOIN dim_country  co ON co.country_name = s.country
GROUP BY s.transaction_no, to_date(s.order_date, 'FMMM/FMDD/YYYY'),
         p.product_id, cu.customer_id, co.country_id;

ALTER TABLE fact_orders ENABLE TRIGGER USER;

COMMIT;

-- =============================================================================
-- Contrôles post-chargement
-- =============================================================================

SELECT 'stg_raw_orders'  AS table_name, count(*) FROM stg_raw_orders
UNION ALL SELECT 'dim_category', count(*) FROM dim_category
UNION ALL SELECT 'dim_country',  count(*) FROM dim_country
UNION ALL SELECT 'dim_product',  count(*) FROM dim_product
UNION ALL SELECT 'dim_customer', count(*) FROM dim_customer
UNION ALL SELECT 'fact_orders',  count(*) FROM fact_orders
ORDER BY 1;

SELECT count(DISTINCT transaction_no)                        AS transactions,
       count(DISTINCT transaction_no) FILTER (WHERE is_cancelled) AS cancelled,
       round(sum(line_amount) FILTER (WHERE NOT is_cancelled), 2) AS gross_revenue
FROM fact_orders;
