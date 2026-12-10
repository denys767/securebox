#!/usr/bin/env bash
# AWS Config для SecureBox поза CloudFormation (WP5).
#
# Чому скриптом: у Learner Lab ресурс AWS::Config::ConfigurationRecorder не проходить
# стабілізацію в CloudFormation (NotStabilized) і відкочує весь стек monitoring.
# Ті самі виклики API напряму працюють. Роль — service-linked AWSServiceRoleForConfig
# (LabRole не довіряє config.amazonaws.com).
#
#   bash automation/config/enable-config.sh            # створити/оновити, ідемпотентно
#   bash automation/config/enable-config.sh --delete   # прибрати (для destroy-all.sh)
set -euo pipefail
REGION="${AWS_REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$REGION"
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
REC=securebox-recorder
CH=securebox-channel
RULES=(securebox-no-public-file-access securebox-file-encryption securebox-file-tls securebox-trail-enabled)

exp() { aws cloudformation list-exports --query "Exports[?Name=='$1'].Value | [0]" --output text; }

if [[ "${1:-}" == "--delete" ]]; then
  for r in "${RULES[@]}"; do aws configservice delete-config-rule --config-rule-name "$r" 2>/dev/null || true; done
  aws configservice stop-configuration-recorder --configuration-recorder-name "$REC" 2>/dev/null || true
  aws configservice delete-delivery-channel --delivery-channel-name "$CH" 2>/dev/null || true
  aws configservice delete-configuration-recorder --configuration-recorder-name "$REC" 2>/dev/null || true
  echo "AWS Config: прибрано"; exit 0
fi

ROLE="arn:aws:iam::${ACCOUNT}:role/aws-service-role/config.amazonaws.com/AWSServiceRoleForConfig"
aws iam get-role --role-name AWSServiceRoleForConfig >/dev/null 2>&1 || \
  aws iam create-service-linked-role --aws-service-name config.amazonaws.com >/dev/null

CFG_BUCKET="$(exp securebox-ConfigDeliveryBucketName)"
FILES_BUCKET="$(exp securebox-FilesBucketName)"
LOG_BUCKET="$(exp securebox-LogBucketName)"
[[ "$CFG_BUCKET" == "None" || -z "$CFG_BUCKET" ]] && { echo "немає export securebox-ConfigDeliveryBucketName (EnableConfig=false?)" >&2; exit 2; }

# В регіоні може бути лише один recorder: якщо є чужий — використовуємо його ім'я
EXISTING="$(aws configservice describe-configuration-recorders --query 'ConfigurationRecorders[0].name' --output text)"
[[ "$EXISTING" != "None" && -n "$EXISTING" ]] && REC="$EXISTING"
EXISTING_CH="$(aws configservice describe-delivery-channels --query 'DeliveryChannels[0].name' --output text)"
[[ "$EXISTING_CH" != "None" && -n "$EXISTING_CH" ]] && CH="$EXISTING_CH"

aws configservice put-configuration-recorder --configuration-recorder "{
  \"name\": \"$REC\", \"roleARN\": \"$ROLE\",
  \"recordingGroup\": {\"allSupported\": false, \"includeGlobalResourceTypes\": false,
                       \"resourceTypes\": [\"AWS::S3::Bucket\", \"AWS::CloudTrail::Trail\"]}}"
aws configservice put-delivery-channel --delivery-channel "{\"name\": \"$CH\", \"s3BucketName\": \"$CFG_BUCKET\"}"
aws configservice start-configuration-recorder --configuration-recorder-name "$REC"

rule() {  # name identifier scope-json input-json
  local json="{\"ConfigRuleName\":\"$1\",\"Source\":{\"Owner\":\"AWS\",\"SourceIdentifier\":\"$2\"}"
  [[ -n "$3" ]] && json+=",\"Scope\":$3"
  [[ -n "$4" ]] && json+=",\"InputParameters\":$(jq -Rn --arg v "$4" '$v')"
  json+="}"
  aws configservice put-config-rule --config-rule "$json" \
    --tags Key=Project,Value=SecureBox Key=Owner,Value=WP5
}
SCOPE="{\"ComplianceResourceTypes\":[\"AWS::S3::Bucket\"],\"ComplianceResourceId\":\"$FILES_BUCKET\"}"
rule securebox-no-public-file-access S3_BUCKET_LEVEL_PUBLIC_ACCESS_PROHIBITED "$SCOPE" ""
rule securebox-file-encryption       S3_BUCKET_SERVER_SIDE_ENCRYPTION_ENABLED "$SCOPE" ""
rule securebox-file-tls              S3_BUCKET_SSL_REQUESTS_ONLY             "$SCOPE" ""
rule securebox-trail-enabled         CLOUD_TRAIL_ENABLED "" "{\"s3BucketName\":\"$LOG_BUCKET\"}"

aws configservice describe-configuration-recorder-status \
  --query 'ConfigurationRecordersStatus[0].[name,recording,lastStatus]' --output text
echo "AWS Config: recorder $REC, channel $CH -> s3://$CFG_BUCKET, 4 правила"
