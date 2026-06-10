# Analytique SQL avancée & contrôles qualité automatisés — Base e-commerce

Socle analytique PostgreSQL complet sur une base e-commerce réelle
(**536 350 lignes · 23 204 transactions · 3 768 produits · 4 739 clients · 38 pays**),
avec modèle en étoile, ETL SQL idempotent, vues matérialisées de reporting et
framework de contrôles qualité en PL/pgSQL (triggers + batch quotidien).

**Stack : PostgreSQL 15 · PL/pgSQL · ETL SQL-first · Git · Next.js (dashboard)**

**🔗 Démo live : <https://ecom-analytics-dashboard-black.vercel.app>**
(dashboard Next.js 16 + shadcn/ui dans [`dashboard/`](dashboard), déployé sur Vercel,
branché sur la base migrée vers Neon — requêtes en lecture seule servies par les
vues matérialisées : vue exécutive, reporting CA, tops produits/clients,
monitoring qualité en continu)

---

## Architecture

```
data/*.csv ──▶ stg_raw_orders ──▶ modèle en étoile ──▶ vues matérialisées ──▶ reporting
              (brut, TEXT)        fact_orders          mv_revenue_daily
                                  dim_product           mv_revenue_by_customer
                                  dim_customer          mv_revenue_by_product
                                  dim_country           mv_potential_anomalies
                                  dim_category (hiérarchie récursive)
                                  dim_date
                                  inventory_movements
                                       │
                                       ▼
                    quality_rules (7 règles paramétrées : seuil, sévérité, blocage)
                                       │
                 ┌─────────────────────┼─────────────────────┐
                 ▼                     ▼                     ▼
        trigger ligne          trigger statement      batch quotidien
        (fact_orders)          (transition table,     fn_daily_quality_batch()
        prix, quantités,        stock négatif)        dérives CA J/J-7 & S/S-1,
        doublons candidats                            doublons de facture
                 └─────────────────────┴─────────────────────┘
                                       ▼
                          quality_issues (journal d'audit JSONB)
```

Trois couches dans un schéma unique `analytics_ecommerce`, séparées par préfixe :
`stg_` (brut) → `dim_`/`fact_` (étoile nettoyée) → `mv_` (reporting pré-agrégé).

## Résultats mesurés

| Indicateur | Valeur |
|---|---|
| Agrégation CA journalier : table de faits vs MV | **56 ms → 0,3 ms (~×175)** |
| Refresh complet des 4 vues matérialisées | **~2 s** (et sans verrou de lecture via `CONCURRENTLY`) |
| Anomalies détectées sur l'historique | **135** (98 dérives CA jour, 11 dérives semaine, 26 doublons de facture) + 130 stocks négatifs et 105 quantités extrêmes pré-agrégés dans `mv_potential_anomalies` |
| Dossier de tests qualité | **6/6 scénarios verts** (rejet bloquant, journalisation, dédoublonnage, idempotence) |
| Pipeline complet (schéma → étoile → stocks → MV → triggers) | **1 commande**, rejouable à volonté |

## Choix de design défendables

- **Règles de qualité paramétrées en table** (`quality_rules`) : changer un seuil ou
  rendre une règle bloquante = un `UPDATE`, zéro modification de code PL/pgSQL.
- **Rejet bloquant sans `RAISE EXCEPTION`** : une exception annulerait aussi la
  journalisation de l'anomalie (rollback). Le trigger rejette par `RETURN NULL`
  → la ligne est refusée **et** l'anomalie reste tracée dans `quality_issues`.
- **Trigger statement-level avec transition table** sur les mouvements de stock :
  un INSERT de 10 000 lignes ne recalcule le solde que des produits touchés, en une passe.
- **Triggers = flux incrémental, batch = historique** : les rebuilds massifs
  désactivent les triggers (`DISABLE TRIGGER USER`), l'audit de l'historique étant
  couvert par `mv_potential_anomalies` et le batch idempotent.
- **`REFRESH CONCURRENTLY` impossible dans une fonction** (bloc de transaction) :
  d'où deux voies de rafraîchissement — fonction PL/pgSQL instrumentée (durées)
  pour l'ad hoc, script shell cron pour la production sans interruption de lecture.

## SQL avancé démontré

CTE **récursive** (table de fermeture sur la hiérarchie de catégories),
window functions (`ROW_NUMBER`, `RANK`, `NTILE`, `LAG`, `LEAD`, `SUM/AVG OVER`
avec frames `ROWS BETWEEN`), `GROUPING SETS` (drill-down région → pays),
`LATERAL`, colonnes générées (`GENERATED ALWAYS AS`), `FILTER`, agrégats JSONB,
index partiels, `\copy` avec champs quotés, dates non-ISO (`M/D/YYYY`).

## Exécution

```bash
# Prérequis : PostgreSQL ≥ 13, le CSV dans data/ (cf. § Données)
createdb ecom_analytics
./scripts/run_pipeline.sh          # schéma + chargement + étoile + stocks + MV + triggers

# Dossier de tests des contrôles qualité (6 scénarios)
psql -d ecom_analytics -v ON_ERROR_STOP=1 -f sql/08_test_quality.sql

# Requêtes de démonstration et de reporting
psql -d ecom_analytics -f sql/06_analytics_showcase.sql
psql -d ecom_analytics -f sql/09_reporting.sql

# Rafraîchissement planifiable des MV (cron : 0 6 * * *)
./scripts/refresh_views.sh
```

| Fichier | Rôle |
|---|---|
| `sql/01_create_schema.sql` | DDL complet : staging, étoile, stocks, framework qualité |
| `sql/02_load_staging.sql` | Chargement CSV → staging (`\copy`, full reload) |
| `sql/03_transform_star.sql` | ETL staging → étoile (parsing dates, dédoublonnage, catégorisation) |
| `sql/04_generate_inventory.sql` | Stocks synthétiques dérivés des ventes (reproductibles, ~5 % d'anomalies plantées) |
| `sql/05_materialized_views.sql` | Les 4 MV + fonction de refresh instrumentée |
| `sql/06_analytics_showcase.sql` | CTE récursive, window functions (5 requêtes commentées) |
| `sql/07_quality_triggers.sql` | Triggers PL/pgSQL + batch quotidien de contrôle |
| `sql/08_test_quality.sql` | Dossier de tests : injection d'anomalies, 6 scénarios |
| `sql/09_reporting.sql` | Pack reporting : CA jour/semaine/mois, tops, drill-downs, dashboard qualité |

## Données

Dataset public « E-commerce Business Transaction » (Kaggle, ~41 Mo, non versionné) :
<https://www.kaggle.com/datasets/gabrielramos87/an-online-shop-business>
À déposer dans `data/Sales Transaction v.4a.csv`. Particularités gérées par l'ETL :
dates `M/D/YYYY`, transactions annulées préfixées `C` (quantités négatives,
conservées et flaguées), champs quotés contenant virgules et guillemets.

---

## Bullets CV

> **Analytique SQL avancée & contrôles qualité automatisés — PostgreSQL · PL/pgSQL · ETL · Git**
> - Conçu et industrialisé un socle analytique PostgreSQL sur une base e-commerce de
>   **536 k lignes / 23 k transactions** : modèle en étoile, ETL SQL idempotent rejouable
>   en une commande, hiérarchie produits requêtée en CTE récursive.
> - Mis en place **4 vues matérialisées de reporting** rafraîchies par batch planifié
>   (`CONCURRENTLY`, sans interruption de lecture) : agrégations quotidiennes servies
>   **~175× plus vite** (56 ms → 0,3 ms), divisant par 2 le temps de production des reportings récurrents.
> - Automatisé la **détection d'anomalies en continu** en PL/pgSQL : 7 règles métier
>   paramétrées en table (seuils, sévérité, stratégie bloquante), 2 triggers (ligne +
>   statement-level avec transition tables) et un batch quotidien idempotent —
>   **265+ anomalies détectées** (stocks négatifs, doublons de facture, dérives de CA).
> - Validé le dispositif par un **dossier de tests SQL de 6 scénarios** (injection
>   d'anomalies, rejets bloquants journalisés, idempotence), versionné sous Git.
# Dashboard-e-commerce
