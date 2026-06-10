#!/usr/bin/env bash
# Migration de la base locale ecom_analytics vers une base Postgres hébergée
# (Neon / Supabase / autre). Copie le schéma analytics_ecommerce complet
# (tables, données, vues matérialisées, fonctions, triggers) SAUF les données
# de staging (536k lignes inutiles au dashboard).
#
# Usage :
#   ./scripts/migrate_to_neon.sh "postgres://user:pwd@ep-xxx.neon.tech/neondb?sslmode=require"
#
# Le rôle utilisé dans l'URL doit pouvoir créer un schéma (rôle owner Neon).
set -euo pipefail

REMOTE_URL="${1:?Usage: $0 <url_postgres_distante>}"
LOCAL_DB="${2:-ecom_analytics}"

echo "==> Dump du schéma analytics_ecommerce (hors données de staging)..."
pg_dump -d "$LOCAL_DB" \
    --schema=analytics_ecommerce \
    --exclude-table-data='analytics_ecommerce.stg_raw_orders' \
    --no-owner --no-privileges \
    > /tmp/ecom_analytics.sql

echo "==> Taille du dump : $(du -h /tmp/ecom_analytics.sql | cut -f1)"

echo "==> Restauration vers la base distante..."
psql "$REMOTE_URL" -v ON_ERROR_STOP=1 -q -f /tmp/ecom_analytics.sql

echo "==> Vérification..."
psql "$REMOTE_URL" -c "
  SELECT 'fact_orders' AS t, count(*) FROM analytics_ecommerce.fact_orders
  UNION ALL SELECT 'inventory_movements', count(*) FROM analytics_ecommerce.inventory_movements
  UNION ALL SELECT 'quality_issues', count(*) FROM analytics_ecommerce.quality_issues
  UNION ALL SELECT 'mv_revenue_daily', count(*) FROM analytics_ecommerce.mv_revenue_daily;"

echo "==> Migration terminée. Utiliser cette URL comme DATABASE_URL du dashboard."
