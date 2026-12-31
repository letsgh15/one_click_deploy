#!/bin/bash
set -euo pipefail

PROJECT_ID=${1:-""}
if [[ -z "$PROJECT_ID" ]]; then
  echo "Użycie: $0 <gcp-project-id>"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/tf-env.sh"
load_tf_env "$PROJECT_ID"

echo "UWAGA: To usunie cały klaster i dane kursu!"
read -r -p "Wpisz 'kasuj' żeby potwierdzić: " CONFIRM
[[ "$CONFIRM" != "kasuj" ]] && echo "Anulowano." && exit 0

cd "$TF_DIR"
tf_init
terraform destroy -auto-approve
echo "Klaster usunięty."
