-- =============================================================================
-- 01_create_schema.sql
-- Schéma analytics_ecommerce — version 1 : staging, dimensions, faits,
-- mouvements de stock, framework qualité.
-- Idempotent : rejouable sur une base existante.
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS analytics_ecommerce;
SET search_path TO analytics_ecommerce;

-- =============================================================================
-- 1. COUCHE STAGING — import brut, tout en TEXT, aucune contrainte métier
-- =============================================================================

CREATE TABLE IF NOT EXISTS stg_raw_orders (
    raw_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    transaction_no  text,
    order_date      text,           -- format source : M/D/YYYY
    product_no      text,
    product_name    text,
    unit_price      text,
    quantity        text,
    customer_no     text,
    country         text,
    loaded_at       timestamptz NOT NULL DEFAULT now()
);

-- =============================================================================
-- 2. DIMENSIONS
-- =============================================================================

-- Hiérarchie de catégories produit (synthétique : le CSV n'a pas de catégories).
-- Auto-référencée -> support de la CTE récursive du socle analytique.
CREATE TABLE IF NOT EXISTS dim_category (
    category_id         int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    category_name       text NOT NULL UNIQUE,
    parent_category_id  int  REFERENCES dim_category (category_id)
);

CREATE TABLE IF NOT EXISTS dim_product (
    product_id    int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_no    text NOT NULL UNIQUE,                 -- clé naturelle source
    product_name  text NOT NULL,
    category_id   int  REFERENCES dim_category (category_id)
);

CREATE TABLE IF NOT EXISTS dim_country (
    country_id    int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    country_name  text NOT NULL UNIQUE,
    region        text NOT NULL DEFAULT 'Other'         -- Europe / Asia / ...
);

CREATE TABLE IF NOT EXISTS dim_customer (
    customer_id       int  GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_no       text NOT NULL UNIQUE,             -- clé naturelle source
    home_country_id   int  REFERENCES dim_country (country_id),
    first_order_date  date,
    last_order_date   date
);

-- Dimension temps pré-générée (une ligne par jour couvrant la période + marge).
CREATE TABLE IF NOT EXISTS dim_date (
    date_id       date PRIMARY KEY,
    year          smallint NOT NULL,
    quarter       smallint NOT NULL,
    month         smallint NOT NULL,
    month_name    text     NOT NULL,
    week_of_year  smallint NOT NULL,   -- semaine ISO
    day_of_month  smallint NOT NULL,
    day_of_week   smallint NOT NULL,   -- 1 = lundi (ISO)
    is_weekend    boolean  NOT NULL
);

-- =============================================================================
-- 3. TABLE DE FAITS — grain : ligne de commande
--    (1 transaction = N lignes ; doublons exacts agrégés à l'ETL,
--     d'où l'unicité transaction_no x product_id)
-- =============================================================================

CREATE TABLE IF NOT EXISTS fact_orders (
    order_line_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    transaction_no  text          NOT NULL,
    order_date      date          NOT NULL REFERENCES dim_date (date_id),
    product_id      int           NOT NULL REFERENCES dim_product (product_id),
    customer_id     int           NOT NULL REFERENCES dim_customer (customer_id),
    country_id      int           NOT NULL REFERENCES dim_country (country_id),
    quantity        int           NOT NULL,
    unit_price      numeric(12,2) NOT NULL,
    line_amount     numeric(14,2) GENERATED ALWAYS AS (quantity * unit_price) STORED,
    is_cancelled    boolean       NOT NULL DEFAULT false,  -- TransactionNo préfixé 'C'
    inserted_at     timestamptz   NOT NULL DEFAULT now(),
    CONSTRAINT uq_fact_orders_txn_product UNIQUE (transaction_no, product_id)
);

CREATE INDEX IF NOT EXISTS ix_fact_orders_order_date  ON fact_orders (order_date);
CREATE INDEX IF NOT EXISTS ix_fact_orders_customer    ON fact_orders (customer_id);
CREATE INDEX IF NOT EXISTS ix_fact_orders_product     ON fact_orders (product_id);
CREATE INDEX IF NOT EXISTS ix_fact_orders_country     ON fact_orders (country_id);
CREATE INDEX IF NOT EXISTS ix_fact_orders_transaction ON fact_orders (transaction_no);

-- =============================================================================
-- 4. STOCK — journal de mouvements (le stock courant = somme des deltas ;
--    exposé plus tard via vue matérialisée de snapshot)
-- =============================================================================

CREATE TABLE IF NOT EXISTS inventory_movements (
    movement_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id      int         NOT NULL REFERENCES dim_product (product_id),
    movement_date   date        NOT NULL REFERENCES dim_date (date_id),
    movement_type   text        NOT NULL CHECK (movement_type IN
                        ('initial_stock', 'purchase_in', 'sale_out',
                         'return_in', 'adjustment')),
    quantity_delta  int         NOT NULL,   -- positif = entrée, négatif = sortie
    transaction_no  text,                   -- renseigné pour sale_out / return_in
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_inv_mov_product_date
    ON inventory_movements (product_id, movement_date);

-- =============================================================================
-- 5. FRAMEWORK QUALITÉ
--    Règles configurables en table (seuils, sévérité, blocant ou non) ;
--    toute anomalie (trigger ou batch) est journalisée dans quality_issues.
-- =============================================================================

CREATE TABLE IF NOT EXISTS quality_rules (
    rule_code    text    PRIMARY KEY,        -- ex : 'NEG_QUANTITY', 'DUP_INVOICE'
    description  text    NOT NULL,
    severity     text    NOT NULL DEFAULT 'warning'
                 CHECK (severity IN ('info', 'warning', 'critical')),
    threshold    numeric,                    -- sens propre à chaque règle
    is_blocking  boolean NOT NULL DEFAULT false,  -- true => le trigger rejette la ligne
    enabled      boolean NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS quality_issues (
    issue_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    detected_at   timestamptz NOT NULL DEFAULT now(),
    rule_code     text        NOT NULL REFERENCES quality_rules (rule_code),
    source_table  text        NOT NULL,      -- ex : 'fact_orders'
    record_key    text,                      -- clé de la ligne concernée
    details       jsonb,                     -- contexte libre (valeurs, seuils...)
    resolved      boolean     NOT NULL DEFAULT false
);

CREATE INDEX IF NOT EXISTS ix_quality_issues_detected ON quality_issues (detected_at);
CREATE INDEX IF NOT EXISTS ix_quality_issues_rule     ON quality_issues (rule_code);
CREATE INDEX IF NOT EXISTS ix_quality_issues_open
    ON quality_issues (rule_code, detected_at) WHERE NOT resolved;

-- Règles de qualité v1 (les seuils sont ajustables sans toucher au code PL/pgSQL)
INSERT INTO quality_rules (rule_code, description, severity, threshold, is_blocking) VALUES
    ('NEG_QUANTITY',    'Quantité négative hors annulation',                    'critical', NULL, false),
    ('HUGE_QUANTITY',   'Quantité anormalement élevée (> seuil)',               'warning',  1000, false),
    ('BAD_UNIT_PRICE',  'Prix unitaire nul ou négatif',                         'critical', 0,    true),
    ('DUP_INVOICE',     'Doublon de facture (même client, date, montant)',      'warning',  NULL, false),
    ('NEG_STOCK',       'Stock courant négatif après mouvement',                'critical', 0,    false),
    ('REVENUE_DRIFT_D', 'Dérive CA jour J vs moyenne mobile 7j (> seuil %)',    'warning',  40,   false),
    ('REVENUE_DRIFT_W', 'Dérive CA semaine S vs S-1 (> seuil %)',               'warning',  30,   false)
ON CONFLICT (rule_code) DO NOTHING;

-- =============================================================================
-- 6. PRÉ-REMPLISSAGE dim_date (couvre la période source + marge)
-- =============================================================================

INSERT INTO dim_date (date_id, year, quarter, month, month_name,
                      week_of_year, day_of_month, day_of_week, is_weekend)
SELECT d::date,
       EXTRACT(year       FROM d)::smallint,
       EXTRACT(quarter    FROM d)::smallint,
       EXTRACT(month      FROM d)::smallint,
       to_char(d, 'TMMonth'),
       EXTRACT(week       FROM d)::smallint,
       EXTRACT(day        FROM d)::smallint,
       EXTRACT(isodow     FROM d)::smallint,
       EXTRACT(isodow     FROM d) IN (6, 7)
FROM generate_series('2018-01-01'::date, '2020-12-31'::date, interval '1 day') AS d
ON CONFLICT (date_id) DO NOTHING;
