#!/usr/bin/env bash
set -euo pipefail

echo "[*] Running Zero-Trust Infrastructure Health Check..."

REQUIRED_CONTAINERS=("zt-cloudflared" "zt-nginx" "zt-postgres" "zt-redis" "zt-prometheus" "zt-grafana")

for container in "${REQUIRED_CONTAINERS[@]}"; do
    if [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || echo "false")" == "true" ]; then
        echo "[✔] Container '$container' is running."
    else
        echo "[✘] ERROR: Container '$container' is NOT running!"
        exit 1
    fi
done

echo "[*] Testing Nginx health endpoint (/health)..."
NGINX_HEALTH=$(docker exec zt-nginx wget -qO- http://localhost/health || echo "failed")
if echo "$NGINX_HEALTH" | grep -q "ok"; then
    echo "[✔] Nginx gateway health check passed: $NGINX_HEALTH"
else
    echo "[✘] ERROR: Nginx gateway health check failed!"
    exit 1
fi

echo "[+] All core infrastructure components are healthy!"
