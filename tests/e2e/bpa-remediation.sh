#!/usr/bin/env bash
# Демо-крок 6: вимикаємо Block Public Access на бакеті файлів і чекаємо, поки
# remediate-bpa (EventBridge ← CloudTrail) поверне його. Код виходу 0 = відновлено.
set -uo pipefail
REGION="${AWS_REGION:-us-east-1}"
BUCKET="$(aws cloudformation list-exports --region "$REGION" --query "Exports[?Name=='securebox-FilesBucketName'].Value | [0]" --output text)"

state() { aws s3api get-public-access-block --bucket "$BUCKET" \
  --query 'PublicAccessBlockConfiguration.[BlockPublicAcls,IgnorePublicAcls,BlockPublicPolicy,RestrictPublicBuckets]' --output text 2>/dev/null | tr '\t' ' '; }

echo "до:        $(state)"
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=false,IgnorePublicAcls=false,BlockPublicPolicy=false,RestrictPublicBuckets=false
echo "вимкнено:  $(state)   $(date -u +%T)"

for i in $(seq 1 36); do
  sleep 10
  s="$(state)"
  if [[ "$s" == "True True True True" ]]; then echo "відновлено через ~$((i*10)) с: $s"; exit 0; fi
done
echo "НЕ відновлено за 6 хв: $(state)"; exit 1
