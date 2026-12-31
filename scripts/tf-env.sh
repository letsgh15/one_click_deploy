#!/bin/bash
# Wspólne ustawienia Terraforma dla deploy.sh i destroy.sh (do użycia przez source).
# Wczytuje .env i przekazuje projekt oraz hasła jako TF_VAR_*, żeby nie trafiały
# do argumentów polecenia.

TF_ENV_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC2034 # używane w skryptach, które wczytują ten plik
TF_DIR="$TF_ENV_ROOT/terraform"
# Ten sam prefix co TF_STATE_PREFIX w .github/workflows/deploy.yml
TF_STATE_PREFIX="one-click-deploy/state"

load_tf_env() {
  local project_id="$1" var

  if [[ ! -f "$TF_ENV_ROOT/.env" ]]; then
    echo "❌ Błąd: Plik .env nie istnieje (wymagane zmienne: README, sekcja Konfiguracja sekretów)" >&2
    exit 1
  fi
  source "$TF_ENV_ROOT/.env"

  for var in TF_STATE_BUCKET REGION ZONE \
    AIRFLOW_ADMIN_PASSWORD AIRFLOW_ANALYST_PASSWORD \
    JUPYTERHUB_ADMIN_PASSWORD JUPYTERHUB_ANALYST_PASSWORD \
    GRAFANA_ADMIN_PASSWORD; do
    if [[ -z "${!var:-}" ]]; then
      echo "❌ Błąd: Zmienna '$var' nie jest ustawiona w .env" >&2
      exit 1
    fi
  done

  # Argument skryptu ma pierwszeństwo przed PROJECT_ID z .env
  # shellcheck disable=SC2034 # używane w skryptach, które wczytują ten plik
  PROJECT_ID="$project_id"
  export TF_VAR_project_id="$project_id"
  export TF_VAR_region="$REGION"
  export TF_VAR_zone="$ZONE"
  export TF_VAR_airflow_admin_password="$AIRFLOW_ADMIN_PASSWORD"
  export TF_VAR_airflow_analyst_password="$AIRFLOW_ANALYST_PASSWORD"
  export TF_VAR_jupyterhub_admin_password="$JUPYTERHUB_ADMIN_PASSWORD"
  export TF_VAR_jupyterhub_analyst_password="$JUPYTERHUB_ANALYST_PASSWORD"
  export TF_VAR_grafana_admin_password="$GRAFANA_ADMIN_PASSWORD"
}

tf_init() {
  terraform init \
    -backend-config="bucket=$TF_STATE_BUCKET" \
    -backend-config="prefix=$TF_STATE_PREFIX"
}
