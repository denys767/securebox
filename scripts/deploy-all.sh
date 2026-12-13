#!/usr/bin/env bash
# SecureBox: розгортання всіх стеків у порядку network -> data -> backup -> identity -> app -> monitoring.
#
#   scripts/deploy-all.sh                                  # усе справжнє
#   scripts/deploy-all.sh --stubs identity,app             # ці стеки замінити заглушками
#   scripts/deploy-all.sh --stubs all --only network,data  # комбінації
#   scripts/deploy-all.sh --only network                   # лише вибрані стеки
#   scripts/deploy-all.sh --skip backup,monitoring         # пропустити
#   scripts/deploy-all.sh --dry-run                        # показати план
#
# Якщо справжнього шаблону ще немає в репозиторії, стек автоматично ставиться заглушкою (з попередженням).
# LabRoleArn визначається автоматично. Теги: Project=SecureBox, Owner=WPn.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

STUBS=""; ONLY=""; SKIP=""; DRY=0; SEED=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stubs)   STUBS="$2"; shift 2 ;;
    --stubs=*) STUBS="${1#*=}"; shift ;;
    --only)    ONLY="$2"; shift 2 ;;
    --only=*)  ONLY="${1#*=}"; shift ;;
    --skip)    SKIP="$2"; shift 2 ;;
    --skip=*)  SKIP="${1#*=}"; shift ;;
    --no-seed) SEED=0; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "невідомий аргумент: $1" ;;
  esac
done

need aws
cd "$REPO_ROOT"

ACCOUNT="$(account_id)"
LAB_ROLE_ARN="$(lab_role_arn)"
ARTIFACTS_BUCKET="securebox-artifacts-${ACCOUNT}"
log "акаунт $ACCOUNT, регіон $AWS_REGION, LabRoleArn $LAB_ROLE_ARN"

ensure_artifacts_bucket() {
  if ! aws s3api head-bucket --bucket "$ARTIFACTS_BUCKET" >/dev/null 2>&1; then
    log "створюю бакет артефактів $ARTIFACTS_BUCKET"
    aws s3api create-bucket --bucket "$ARTIFACTS_BUCKET" >/dev/null
    aws s3api put-public-access-block --bucket "$ARTIFACTS_BUCKET" \
      --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
    aws s3api put-bucket-encryption --bucket "$ARTIFACTS_BUCKET" \
      --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
    aws s3api put-bucket-tagging --bucket "$ARTIFACTS_BUCKET" \
      --tagging 'TagSet=[{Key=Project,Value=SecureBox},{Key=Owner,Value=WP1}]'
  fi
}

deploy_stack() {  # key name template owner is_stub
  local key="$1" name="$2" tpl="$3" owner="$4" is_stub="$5"
  local packaged=".aws-sam/packaged-${key}.yaml"
  mkdir -p .aws-sam

  # SAM-застосунок: збираємо, якщо є sam CLI
  if [[ "$key" == "app" && "$is_stub" == 0 ]] && command -v sam >/dev/null 2>&1; then
    log "sam build для $tpl"
    sam build --template-file "$tpl" --build-dir .aws-sam/build-app >/dev/null
    tpl=".aws-sam/build-app/template.yaml"
  fi

  # package завантажує локальний код (CodeUri/Code) в S3; для шаблонів без коду це no-op
  aws cloudformation package --template-file "$tpl" --s3-bucket "$ARTIFACTS_BUCKET" \
    --s3-prefix "$key" --output-template-file "$packaged" >/dev/null

  # стек після невдалого першого створення не можна оновити — лише видалити
  if [[ "$(aws cloudformation describe-stacks --stack-name "$name" --query 'Stacks[0].StackStatus' --output text 2>/dev/null)" == "ROLLBACK_COMPLETE" ]]; then
    warn "$name у ROLLBACK_COMPLETE -> видаляю перед повторним розгортанням"
    aws cloudformation delete-stack --stack-name "$name"
    aws cloudformation wait stack-delete-complete --stack-name "$name"
  fi

  log "deploy $name ($( [[ $is_stub == 1 ]] && echo STUB || echo real ), Owner=$owner)"
  aws cloudformation deploy \
    --stack-name "$name" \
    --template-file "$packaged" \
    --parameter-overrides "LabRoleArn=$LAB_ROLE_ARN" \
    --capabilities CAPABILITY_AUTO_EXPAND \
    --tags Project=SecureBox "Owner=$owner" "Environment=${SB_ENV:-demo}" \
    --no-fail-on-empty-changeset
}

[[ $DRY == 0 ]] && ensure_artifacts_bucket

DEPLOYED_IDENTITY_REAL=0
for row in "${STACKS[@]}"; do
  IFS='|' read -r key name real stub owner <<<"$row"
  if [[ -n "$ONLY" ]] && ! in_list "$key" "$ONLY"; then continue; fi
  if [[ -n "$SKIP" ]] && in_list "$key" "$SKIP"; then continue; fi

  tpl="$real"; is_stub=0
  if [[ -n "$STUBS" ]] && in_list "$key" "$STUBS"; then
    if [[ -z "$stub" ]]; then log "пропускаю $name: заглушки немає (не потрібна іншим стекам)"; continue; fi
    tpl="$stub"; is_stub=1
  elif [[ ! -f "$real" ]]; then
    if [[ -z "$stub" ]]; then warn "пропускаю $name: $real ще немає"; continue; fi
    warn "$real ще немає -> ставлю заглушку $stub"
    tpl="$stub"; is_stub=1
  fi

  if [[ $DRY == 1 ]]; then
    echo "$name <- $tpl $( [[ $is_stub == 1 ]] && echo '(stub)' )"; continue
  fi
  deploy_stack "$key" "$name" "$tpl" "$owner" "$is_stub"
  [[ "$key" == "identity" && $is_stub == 0 ]] && DEPLOYED_IDENTITY_REAL=1
  if [[ "$key" == "monitoring" && $is_stub == 0 && -f automation/config/enable-config.sh ]]; then
    log "automation/config/enable-config.sh (AWS Config поза CloudFormation)"
    bash automation/config/enable-config.sh
  fi
done

[[ $DRY == 1 ]] && exit 0

if [[ $DEPLOYED_IDENTITY_REAL == 1 && $SEED == 1 && -f identity/seed-users.sh ]]; then
  log "identity/seed-users.sh"
  # seed-users.sh очікує USER_POOL_ID і TABLE_NAME з identity/env.sh
  ( source identity/env.sh >/dev/null && bash identity/seed-users.sh )
fi

log "exports SecureBox:"
aws cloudformation list-exports \
  --query "Exports[?starts_with(Name,'securebox-')].[Name,Value]" --output table
