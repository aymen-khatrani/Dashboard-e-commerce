#!/usr/bin/env bash
# Pipeline ETL complet : schéma -> staging -> étoile -> stocks.
# Usage : ./scripts/run_pipeline.sh [nom_de_base]   (défaut : ecom_analytics)
set -euo pipefail
cd "$(dirname "$0")/.."

DB="${1:-ecom_analytics}"

for f in sql/01_create_schema.sql \
         sql/02_load_staging.sql \
         sql/03_transform_star.sql \
         sql/04_generate_inventory.sql \
         sql/05_materialized_views.sql \
         sql/07_quality_triggers.sql; do
    echo "==> $f"
    psql -d "$DB" -v ON_ERROR_STOP=1 -f "$f"
done

echo "Pipeline terminé."
