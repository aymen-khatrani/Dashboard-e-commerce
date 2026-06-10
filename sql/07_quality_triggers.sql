-- =============================================================================
-- 07_quality_triggers.sql
-- Contrôles qualité automatisés : triggers PL/pgSQL + batch quotidien.
--
-- Architecture des contrôles :
--   - Règles LIGNE (prix, quantité, doublon candidat)  -> triggers sur fact_orders
--   - Règle  STOCK (solde négatif)                     -> trigger statement-level
--                                                         sur inventory_movements
--   - Règles ENSEMBLISTES (dérives CA, doublons sûrs)  -> batch fn_daily_quality_batch
--
-- Stratégie blocante/non-blocante, lue dans quality_rules.is_blocking :
--   - non bloquant : la ligne est écrite, l'anomalie est journalisée
--   - bloquant     : la ligne est REJETÉE (RETURN NULL) mais l'anomalie reste
--                    journalisée — pas de RAISE EXCEPTION, qui annulerait
--                    aussi l'écriture dans quality_issues (rollback).
--
-- Les triggers sont réservés au flux INCRÉMENTAL : les rebuilds historiques
-- (scripts 03/04) les désactivent (ALTER TABLE ... DISABLE TRIGGER USER),
-- l'historique étant couvert par mv_potential_anomalies et le batch.
-- =============================================================================

SET search_path TO analytics_ecommerce;

-- =============================================================================
-- 1. Trigger ligne sur fact_orders : prix, quantités, doublon candidat
-- =============================================================================

CREATE OR REPLACE FUNCTION trg_fact_orders_quality()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    r        quality_rules%ROWTYPE;
    v_key    text := NEW.transaction_no || '|' || NEW.product_id;
    v_reject boolean := false;
BEGIN
    -- BAD_UNIT_PRICE : prix unitaire nul ou négatif (bloquant par défaut)
    SELECT * INTO r FROM quality_rules
    WHERE rule_code = 'BAD_UNIT_PRICE' AND enabled;
    IF FOUND AND NEW.unit_price <= coalesce(r.threshold, 0) THEN
        INSERT INTO quality_issues (rule_code, source_table, record_key, details)
        VALUES ('BAD_UNIT_PRICE', 'fact_orders', v_key,
                jsonb_build_object('unit_price', NEW.unit_price,
                                   'transaction_no', NEW.transaction_no,
                                   'blocked', r.is_blocking));
        IF r.is_blocking THEN
            v_reject := true;
            RAISE WARNING 'fact_orders: ligne % rejetée (BAD_UNIT_PRICE, prix=%)',
                          v_key, NEW.unit_price;
        END IF;
    END IF;

    -- NEG_QUANTITY : quantité négative hors annulation
    SELECT * INTO r FROM quality_rules
    WHERE rule_code = 'NEG_QUANTITY' AND enabled;
    IF FOUND AND NEW.quantity < 0 AND NOT NEW.is_cancelled THEN
        INSERT INTO quality_issues (rule_code, source_table, record_key, details)
        VALUES ('NEG_QUANTITY', 'fact_orders', v_key,
                jsonb_build_object('quantity', NEW.quantity,
                                   'transaction_no', NEW.transaction_no,
                                   'blocked', r.is_blocking));
        IF r.is_blocking THEN v_reject := true; END IF;
    END IF;

    -- HUGE_QUANTITY : quantité anormalement élevée (> seuil configurable)
    SELECT * INTO r FROM quality_rules
    WHERE rule_code = 'HUGE_QUANTITY' AND enabled;
    IF FOUND AND NEW.quantity > r.threshold THEN
        INSERT INTO quality_issues (rule_code, source_table, record_key, details)
        VALUES ('HUGE_QUANTITY', 'fact_orders', v_key,
                jsonb_build_object('quantity', NEW.quantity,
                                   'threshold', r.threshold,
                                   'transaction_no', NEW.transaction_no,
                                   'blocked', r.is_blocking));
        IF r.is_blocking THEN v_reject := true; END IF;
    END IF;

    -- DUP_INVOICE (candidat ligne) : même client, même jour, même produit,
    -- même quantité, même prix, mais transaction différente
    SELECT * INTO r FROM quality_rules
    WHERE rule_code = 'DUP_INVOICE' AND enabled;
    IF FOUND AND EXISTS (
        SELECT 1 FROM fact_orders f
        WHERE f.customer_id  = NEW.customer_id
          AND f.order_date   = NEW.order_date
          AND f.product_id   = NEW.product_id
          AND f.quantity     = NEW.quantity
          AND f.unit_price   = NEW.unit_price
          AND f.transaction_no <> NEW.transaction_no
    ) THEN
        INSERT INTO quality_issues (rule_code, source_table, record_key, details)
        VALUES ('DUP_INVOICE', 'fact_orders', v_key,
                jsonb_build_object('transaction_no', NEW.transaction_no,
                                   'order_date', NEW.order_date,
                                   'quantity', NEW.quantity,
                                   'unit_price', NEW.unit_price,
                                   'blocked', r.is_blocking));
        IF r.is_blocking THEN v_reject := true; END IF;
    END IF;

    IF v_reject THEN
        RETURN NULL;     -- rejet silencieux journalisé (cf. en-tête du fichier)
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_quality ON fact_orders;
CREATE TRIGGER trg_quality
    BEFORE INSERT OR UPDATE ON fact_orders
    FOR EACH ROW
    EXECUTE FUNCTION trg_fact_orders_quality();

-- =============================================================================
-- 2. Trigger statement-level sur inventory_movements : stock négatif.
--    Transition table (REFERENCING NEW TABLE) : un INSERT de 10 000 lignes ne
--    recalcule le solde QUE pour les produits réellement touchés, en une passe.
--    Dédoublonnage : pas de nouvelle alerte si une alerte NEG_STOCK est encore
--    ouverte (resolved = false) pour le même produit.
-- =============================================================================

CREATE OR REPLACE FUNCTION trg_inventory_neg_stock()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM quality_rules
                   WHERE rule_code = 'NEG_STOCK' AND enabled) THEN
        RETURN NULL;
    END IF;

    INSERT INTO quality_issues (rule_code, source_table, record_key, details)
    SELECT 'NEG_STOCK',
           'inventory_movements',
           p.product_no,
           jsonb_build_object('product_name', p.product_name,
                              'current_stock', s.current_stock)
    FROM (
        SELECT im.product_id, sum(im.quantity_delta) AS current_stock
        FROM inventory_movements im
        WHERE im.product_id IN (SELECT DISTINCT product_id FROM new_rows)
        GROUP BY im.product_id
        HAVING sum(im.quantity_delta) < 0
    ) s
    JOIN dim_product p USING (product_id)
    WHERE NOT EXISTS (
        SELECT 1 FROM quality_issues qi
        WHERE qi.rule_code  = 'NEG_STOCK'
          AND qi.record_key = p.product_no
          AND NOT qi.resolved
    );

    RETURN NULL;
END;
$$;

-- INSERT uniquement : une transition table n'accepte qu'un seul événement,
-- et inventory_movements est un journal append-only (jamais d'UPDATE).
DROP TRIGGER IF EXISTS trg_neg_stock ON inventory_movements;
CREATE TRIGGER trg_neg_stock
    AFTER INSERT ON inventory_movements
    REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT
    EXECUTE FUNCTION trg_inventory_neg_stock();

-- =============================================================================
-- 3. Batch quotidien : règles ensemblistes (dérives de CA, doublons de facture)
--    Idempotent : une anomalie déjà ouverte (rule_code + record_key, resolved
--    = false) n'est jamais réinsérée. Renvoie le nombre de nouvelles anomalies
--    par règle.
--
--    Planification (après le refresh des MV) :
--      pg_cron : SELECT cron.schedule('quality-batch', '15 6 * * *',
--                  $$SELECT * FROM analytics_ecommerce.fn_daily_quality_batch()$$);
--      ou crontab : psql -d ecom_analytics
--                        -c "SELECT * FROM analytics_ecommerce.fn_daily_quality_batch();"
-- =============================================================================

CREATE OR REPLACE FUNCTION fn_daily_quality_batch()
RETURNS TABLE (rule_code text, new_issues bigint)
LANGUAGE plpgsql
AS $$
DECLARE
    v_threshold_d numeric;
    v_threshold_w numeric;
    v_count       bigint;
BEGIN
    -- ---------------------------------------------------------------
    -- a) REVENUE_DRIFT_D : CA jour J vs moyenne mobile des 7 jours
    --    précédents, au-delà du seuil (%) configuré
    -- ---------------------------------------------------------------
    SELECT threshold INTO v_threshold_d
    FROM quality_rules q WHERE q.rule_code = 'REVENUE_DRIFT_D' AND q.enabled;

    IF v_threshold_d IS NOT NULL THEN
        WITH daily AS (
            SELECT f.order_date,
                   sum(f.line_amount) AS gross_revenue
            FROM fact_orders f
            WHERE NOT f.is_cancelled
            GROUP BY f.order_date
        ),
        windowed AS (
            SELECT order_date,
                   gross_revenue,
                   avg(gross_revenue) OVER (ORDER BY order_date
                        ROWS BETWEEN 7 PRECEDING AND 1 PRECEDING) AS ma7_prev
            FROM daily
        ),
        inserted AS (
            INSERT INTO quality_issues (rule_code, source_table, record_key, details)
            SELECT 'REVENUE_DRIFT_D',
                   'fact_orders',
                   w.order_date::text,
                   jsonb_build_object(
                       'gross_revenue', w.gross_revenue,
                       'moving_avg_7d_prev', round(w.ma7_prev, 2),
                       'drift_pct', round(100.0 * (w.gross_revenue - w.ma7_prev)
                                          / nullif(w.ma7_prev, 0), 1),
                       'threshold_pct', v_threshold_d)
            FROM windowed w
            WHERE w.ma7_prev IS NOT NULL
              AND abs(100.0 * (w.gross_revenue - w.ma7_prev) / nullif(w.ma7_prev, 0))
                  > v_threshold_d
              AND NOT EXISTS (
                  SELECT 1 FROM quality_issues qi
                  WHERE qi.rule_code  = 'REVENUE_DRIFT_D'
                    AND qi.record_key = w.order_date::text
                    AND NOT qi.resolved)
            RETURNING 1
        )
        SELECT count(*) INTO v_count FROM inserted;

        rule_code := 'REVENUE_DRIFT_D'; new_issues := v_count; RETURN NEXT;
    END IF;

    -- ---------------------------------------------------------------
    -- b) REVENUE_DRIFT_W : CA semaine ISO S vs S-1, au-delà du seuil (%).
    --    Les semaines incomplètes (< 5 jours actifs) sont ignorées pour
    --    éviter les faux positifs de bord de période.
    -- ---------------------------------------------------------------
    SELECT threshold INTO v_threshold_w
    FROM quality_rules q WHERE q.rule_code = 'REVENUE_DRIFT_W' AND q.enabled;

    IF v_threshold_w IS NOT NULL THEN
        WITH weekly AS (
            SELECT date_trunc('week', f.order_date)::date AS week_start,
                   sum(f.line_amount)                     AS gross_revenue,
                   count(DISTINCT f.order_date)           AS active_days
            FROM fact_orders f
            WHERE NOT f.is_cancelled
            GROUP BY date_trunc('week', f.order_date)
        ),
        windowed AS (
            SELECT week_start,
                   gross_revenue,
                   lag(gross_revenue) OVER (ORDER BY week_start) AS prev_week_revenue
            FROM weekly
            WHERE active_days >= 5
        ),
        inserted AS (
            INSERT INTO quality_issues (rule_code, source_table, record_key, details)
            SELECT 'REVENUE_DRIFT_W',
                   'fact_orders',
                   w.week_start::text,
                   jsonb_build_object(
                       'gross_revenue', w.gross_revenue,
                       'prev_week_revenue', w.prev_week_revenue,
                       'drift_pct', round(100.0 * (w.gross_revenue - w.prev_week_revenue)
                                          / nullif(w.prev_week_revenue, 0), 1),
                       'threshold_pct', v_threshold_w)
            FROM windowed w
            WHERE w.prev_week_revenue IS NOT NULL
              AND abs(100.0 * (w.gross_revenue - w.prev_week_revenue)
                      / nullif(w.prev_week_revenue, 0)) > v_threshold_w
              AND NOT EXISTS (
                  SELECT 1 FROM quality_issues qi
                  WHERE qi.rule_code  = 'REVENUE_DRIFT_W'
                    AND qi.record_key = w.week_start::text
                    AND NOT qi.resolved)
            RETURNING 1
        )
        SELECT count(*) INTO v_count FROM inserted;

        rule_code := 'REVENUE_DRIFT_W'; new_issues := v_count; RETURN NEXT;
    END IF;

    -- ---------------------------------------------------------------
    -- c) DUP_INVOICE (ensembliste) : même client, même jour, même montant
    --    total, transactions distinctes — version "sûre" du doublon,
    --    impossible à voir ligne à ligne
    -- ---------------------------------------------------------------
    IF EXISTS (SELECT 1 FROM quality_rules q
               WHERE q.rule_code = 'DUP_INVOICE' AND q.enabled) THEN
        WITH invoice AS (
            SELECT f.transaction_no, f.customer_id, f.order_date,
                   sum(f.line_amount) AS total_amount
            FROM fact_orders f
            WHERE NOT f.is_cancelled
            GROUP BY f.transaction_no, f.customer_id, f.order_date
        ),
        dup AS (
            SELECT cu.customer_no, i.order_date, i.total_amount,
                   array_agg(i.transaction_no ORDER BY i.transaction_no) AS transactions
            FROM invoice i
            JOIN dim_customer cu USING (customer_id)
            GROUP BY cu.customer_no, i.order_date, i.total_amount
            HAVING count(*) > 1
        ),
        inserted AS (
            INSERT INTO quality_issues (rule_code, source_table, record_key, details)
            SELECT 'DUP_INVOICE',
                   'fact_orders',
                   d.customer_no || '|' || d.order_date || '|' || d.total_amount,
                   jsonb_build_object('customer_no', d.customer_no,
                                      'order_date', d.order_date,
                                      'total_amount', d.total_amount,
                                      'transactions', d.transactions)
            FROM dup d
            WHERE NOT EXISTS (
                SELECT 1 FROM quality_issues qi
                WHERE qi.rule_code  = 'DUP_INVOICE'
                  AND qi.record_key = d.customer_no || '|' || d.order_date || '|' || d.total_amount
                  AND NOT qi.resolved)
            RETURNING 1
        )
        SELECT count(*) INTO v_count FROM inserted;

        rule_code := 'DUP_INVOICE'; new_issues := v_count; RETURN NEXT;
    END IF;

    RETURN;
END;
$$;
