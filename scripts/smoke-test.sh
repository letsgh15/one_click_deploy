#!/bin/bash
set -euo pipefail

# Sprawdza bucket na DAG-i i czeka, aż Airflow zgłosi gotowość. Niczego nie zmienia.
# Użycie: ./scripts/smoke-test.sh <master-ip> <dag-bucket>
# SMOKE_TIMEOUT — ile sekund czekać na Airflow (domyślnie 60)

if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
  echo "Użycie: $0 <master-ip> <dag-bucket>" >&2
  exit 1
fi

HEALTH_URL="http://$1:30080/health"
DAG_BUCKET="$2"
SMOKE_TIMEOUT=${SMOKE_TIMEOUT:-60}
SMOKE_INTERVAL=${SMOKE_INTERVAL:-15}

if ! gcloud storage buckets describe "gs://$DAG_BUCKET" --format='value(name)' >/dev/null; then
  echo "✗ Bucket na DAG-i jest niedostępny" >&2
  exit 1
fi
echo "✓ Bucket na DAG-i istnieje"

# /health zwraca 200 także przy niedziałającym schedulerze, dlatego sprawdzamy treść.
while true; do
  body="$(curl -fsS --max-time 10 "$HEALTH_URL" 2>/dev/null || true)"
  if jq -e '.metadatabase.status == "healthy" and .scheduler.status == "healthy"' \
    <<<"$body" >/dev/null 2>&1; then
    echo "✓ Airflow: baza i scheduler działają"
    exit 0
  fi
  if ((SECONDS >= SMOKE_TIMEOUT)); then
    echo "✗ Airflow nie jest gotowy po ${SECONDS} s. Ostatnia odpowiedź: ${body:-brak}" >&2
    exit 1
  fi
  echo "  Czekam na Airflow... (${SECONDS}/${SMOKE_TIMEOUT} s)"
  sleep "$SMOKE_INTERVAL"
done
