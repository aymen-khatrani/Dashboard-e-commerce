#!/usr/bin/env bash
# Rafraîchissement batch des vues matérialisées de reporting, SANS verrou de
# lecture (CONCURRENTLY — possible ici car hors bloc de transaction, contrairement
# à la fonction fn_refresh_reporting_views).
#
# Planification quotidienne (crontab -e) :
#   0 6 * * * /chemin/vers/projet/scripts/refresh_views.sh >> /var/log/ecom_refresh.log 2>&1
set -euo pipefail

DB="${1:-ecom_analytics}"

for mv in mv_revenue_daily \
          mv_revenue_by_customer \
          mv_revenue_by_product \
          mv_potential_anomalies; do
    echo "$(date -Iseconds) REFRESH $mv"
    psql -d "$DB" -v ON_ERROR_STOP=1 \
         -c "REFRESH MATERIALIZED VIEW CONCURRENTLY analytics_ecommerce.$mv;"
done

echo "$(date -Iseconds) refresh terminé."
