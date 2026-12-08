#!/usr/bin/env bash
# Спільні функції для deploy-all.sh / destroy-all.sh (WP1).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

# Порядок розгортання. Формат: ключ|ім'я стеку|справжній шаблон|заглушка|Owner
STACKS=(
  "network|securebox-network|infra/network.yaml|contracts/stubs/network.yaml|WP1"
  "data|securebox-data|infra/data.yaml|contracts/stubs/data.yaml|WP4"
  "backup|securebox-backup|infra/backup.yaml||WP4"
  "identity|securebox-identity|infra/identity.yaml|contracts/stubs/identity.yaml|WP3"
  "app|securebox-app|app/template.yaml|contracts/stubs/app.yaml|WP2"
  "monitoring|securebox-monitoring|infra/monitoring.yaml|contracts/stubs/monitoring.yaml|WP5"
)

log()  { printf '\033[1;34m[securebox]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[securebox]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[securebox]\033[0m %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "потрібна команда: $1"; }

account_id() { aws sts get-caller-identity --query Account --output text; }

# LabRoleArn визначається сам: спершу iam:GetRole, інакше будуємо з номера акаунта.
lab_role_arn() {
  local arn
  arn="$(aws iam get-role --role-name LabRole --query Role.Arn --output text 2>/dev/null || true)"
  if [[ -z "$arn" || "$arn" == "None" ]]; then
    arn="arn:aws:iam::$(account_id):role/LabRole"
  fi
  printf '%s' "$arn"
}

stack_status() {
  aws cloudformation describe-stacks --stack-name "$1" \
    --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo "NONE"
}

in_list() {  # in_list <item> <comma-list>
  local item="$1" list=",$2,"
  [[ "$list" == *",$item,"* || "$list" == *",all,"* ]]
}
