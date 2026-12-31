#!/bin/bash
set -euo pipefail

# Sprawdza po HTTP, czy usługi na masterze odpowiadają. Niczego nie zmienia.
# Użycie: ./scripts/smoke-test.sh <master-ip>
# SMOKE_TIMEOUT — ile sekund łącznie czekać na usługi (domyślnie 60)

MASTER_IP=${1:-""}
if [[ -z "$MASTER_IP" ]]; then
  echo "Użycie: $0 <master-ip>" >&2
  exit 1
fi

SMOKE_TIMEOUT=${SMOKE_TIMEOUT:-60}
SMOKE_INTERVAL=${SMOKE_INTERVAL:-10}

get() { curl -fsS --max-time 10 "http://$MASTER_IP:$1" 2>/dev/null; }

check_airflow() {
  get 30080/health | jq -e \
    '.metadatabase.status == "healthy" and .scheduler.status == "healthy"' >/dev/null 2>&1
}
check_jupyterhub() { get 30088/hub/health >/dev/null; }
check_grafana()    { get 30300/api/health | jq -e '.database == "ok"' >/dev/null 2>&1; }
check_prometheus() { get 30090/-/ready >/dev/null; }

pending=(airflow jupyterhub grafana prometheus)
while true; do
  still=()
  for name in "${pending[@]}"; do
    if "check_$name"; then echo "✓ $name"; else still+=("$name"); fi
  done
  if [[ ${#still[@]} -eq 0 ]]; then
    echo "Smoke test zakończony powodzeniem."
    exit 0
  fi
  pending=("${still[@]}")
  if ((SECONDS >= SMOKE_TIMEOUT)); then
    echo "✗ Bez poprawnej odpowiedzi po ${SECONDS} s: ${pending[*]}" >&2
    exit 1
  fi
  echo "  Czekam na: ${pending[*]}"
  sleep "$SMOKE_INTERVAL"
done
