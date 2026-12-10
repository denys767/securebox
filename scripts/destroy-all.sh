#!/usr/bin/env bash
# SecureBox: видалення стеків у зворотному порядку (monitoring -> app -> identity -> backup -> data -> network).
#
#   scripts/destroy-all.sh                # усе (з підтвердженням)
#   scripts/destroy-all.sh --only app     # лише вибрані
#   scripts/destroy-all.sh --yes          # без запитання
#   scripts/destroy-all.sh --empty-buckets  # спершу очистити securebox-бакети (включно з версіями)
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ONLY=""; YES=0; EMPTY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --only) ONLY="$2"; shift 2 ;;
    --only=*) ONLY="${1#*=}"; shift ;;
    --yes|-y) YES=1; shift ;;
    --empty-buckets) EMPTY=1; shift ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) die "невідомий аргумент: $1" ;;
  esac
done

need aws
log "акаунт $(account_id), регіон $AWS_REGION"

targets=()
for (( i=${#STACKS[@]}-1; i>=0; i-- )); do
  IFS='|' read -r key name _ _ _ <<<"${STACKS[$i]}"
  if [[ -n "$ONLY" ]] && ! in_list "$key" "$ONLY"; then continue; fi
  [[ "$(stack_status "$name")" == "NONE" ]] && continue
  targets+=("$name")
done

[[ ${#targets[@]} -eq 0 ]] && { log "нічого видаляти"; exit 0; }
log "буде видалено: ${targets[*]}"
if [[ $YES == 0 ]]; then
  read -r -p "Продовжити? [y/N] " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || exit 1
fi

empty_bucket() {
  local b="$1"
  log "очищаю s3://$b (усі версії)"
  aws s3 rm "s3://$b" --recursive >/dev/null 2>&1 || true
  while :; do
    local batch
    batch="$(aws s3api list-object-versions --bucket "$b" --max-items 500 --output json \
      --query '{Objects: [Versions[].{Key:Key,VersionId:VersionId}, DeleteMarkers[].{Key:Key,VersionId:VersionId}][] }' 2>/dev/null || echo '{}')"
    [[ "$batch" == *'"Key"'* ]] || break
    aws s3api delete-objects --bucket "$b" --delete "$batch" >/dev/null
  done
}

for name in "${targets[@]}"; do
  if [[ $EMPTY == 1 ]]; then
    for b in $(aws cloudformation describe-stack-resources --stack-name "$name" \
        --query "StackResources[?ResourceType=='AWS::S3::Bucket'].PhysicalResourceId" --output text); do
      empty_bucket "$b"
    done
  fi
  if [[ "$name" == "securebox-monitoring" && -f "$REPO_ROOT/automation/config/enable-config.sh" ]]; then
    bash "$REPO_ROOT/automation/config/enable-config.sh" --delete || warn "AWS Config не прибрано"
  fi
  log "delete $name"
  aws cloudformation delete-stack --stack-name "$name"
  aws cloudformation wait stack-delete-complete --stack-name "$name" \
    || warn "$name не видалився повністю: перевірте події стеку (часто непорожній бакет -> --empty-buckets)"
done

log "готово. Бакет артефактів securebox-artifacts-* не видаляється автоматично."
