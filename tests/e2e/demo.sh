#!/usr/bin/env bash
# Наскрізний сценарій SecureBox на реальному розгортанні (усі 6 стеків + seed + MFA).
# Він же — сценарій live-демо, кроки 1–5. Крок 6 (BPA) — tests/e2e/bpa-remediation.sh.
#
#   bash tests/e2e/demo.sh            # PASS/FAIL по кожному кроку, код виходу = кількість FAIL
#   SKIP_EXPIRY=1 bash tests/e2e/demo.sh   # без очікування 5 хв на прострочення URL
set -uo pipefail
cd "$(dirname "$0")/../.."

REGION="${AWS_REGION:-us-east-1}"
exp() { aws cloudformation list-exports --region "$REGION" --query "Exports[?Name=='$1'].Value | [0]" --output text; }
API="$(exp securebox-ApiUrl)"; API="${API%/}"
BUCKET="$(exp securebox-FilesBucketName)"
POOL="$(exp securebox-UserPoolId)"
TOK() { bash contracts/tools/get-token.sh "$1"; }
SUB() { aws cognito-idp admin-get-user --region "$REGION" --user-pool-id "$POOL" --username "$1" \
          --query "UserAttributes[?Name=='sub'].Value" --output text; }

FAIL=0
check() {  # $1 = назва, $2 = очікуване, $3 = фактичне
  if [[ "$2" == "$3" ]]; then echo "PASS  $1  ($3)"; else echo "FAIL  $1  (очікувано $2, отримано $3)"; FAIL=$((FAIL+1)); fi
}
call() {  # method path token [body] -> друкує тіло в /tmp/sb.json, повертає HTTP-код
  local m="$1" p="$2" t="$3" b="${4:-}"
  if [[ -n "$b" ]]; then
    curl -s -o /tmp/sb.json -w '%{http_code}' -X "$m" "$API$p" -H "Authorization: $t" -H 'Content-Type: application/json' -d "$b"
  else
    curl -s -o /tmp/sb.json -w '%{http_code}' -X "$m" "$API$p" -H "Authorization: $t"
  fi
}

echo "API=$API  BUCKET=$BUCKET"
A="$(TOK alice)"; B="$(TOK bob)"; C="$(TOK carol)"; D="$(TOK dave)"
BOB_SUB="$(SUB bob)"; CAROL_SUB="$(SUB carol)"

# 1. Alice (org-a) завантажує файл
echo "SecureBox demo $(date -u +%FT%TZ)" > /tmp/sb-demo.txt
SIZE=$(stat -c %s /tmp/sb-demo.txt)
check "1a alice POST /files" 201 "$(call POST /files "$A" "{\"name\":\"report.txt\",\"size\":$SIZE,\"content_type\":\"text/plain\"}")"
FILE_ID="$(jq -r .file_id /tmp/sb.json)"; UP_URL="$(jq -r .upload_url /tmp/sb.json)"
KMS="$(jq -r '.required_headers["x-amz-server-side-encryption-aws-kms-key-id"]' /tmp/sb.json)"
check "1b PUT у S3 за signed URL" 200 "$(curl -s -o /dev/null -w '%{http_code}' -X PUT "$UP_URL" \
  -H 'Content-Type: text/plain' -H 'x-amz-server-side-encryption: aws:kms' \
  -H "x-amz-server-side-encryption-aws-kms-key-id: $KMS" --data-binary @/tmp/sb-demo.txt)"
check "1c alice confirm" 200 "$(call POST "/files/$FILE_ID/confirm" "$A")"

# 2. Bob без grant не бачить файл, після grant — скачує
check "2a bob download без grant" 404 "$(call GET "/files/$FILE_ID/download" "$B")"
check "2b alice grant bob can_download" 201 "$(call POST "/files/$FILE_ID/grants" "$A" "{\"user_sub\":\"$BOB_SUB\",\"can_download\":true,\"can_share\":false}")"
check "2c bob download" 200 "$(call GET "/files/$FILE_ID/download" "$B")"
DL_URL="$(jq -r .download_url /tmp/sb.json)"
check "2d bob GET з S3 = той самий вміст" "$(sha256sum < /tmp/sb-demo.txt)" "$(curl -s "$DL_URL" | sha256sum)"
check "2e bob reshare без can_share" 403 "$(call POST "/files/$FILE_ID/grants" "$B" "{\"user_sub\":\"$CAROL_SUB\"}")"

# 3. Інша організація
check "3a carol (org-b) download файлу org-a" 404 "$(call GET "/files/$FILE_ID/download" "$C")"
check "3b dave (org-b) grant на файл org-a" 404 "$(call POST "/files/$FILE_ID/grants" "$D" "{\"user_sub\":\"$CAROL_SUB\"}")"
check "3c alice share в org-b" 403 "$(call POST "/files/$FILE_ID/grants" "$A" "{\"user_sub\":\"$CAROL_SUB\"}")"
check "3d без токена" 401 "$(curl -s -o /dev/null -w '%{http_code}' "$API/files")"
# API Gateway відповідає 401 на відсутній токен і 403 на токен з невалідним підписом
check "3e підроблений JWT відхилено" rejected "$(c=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: ${A%.*}.AAAA" "$API/files"); [[ $c == 401 || $c == 403 ]] && echo rejected || echo "$c")"

# 4. S3 напряму
KEY="tenants/org-a/$FILE_ID"
check "4a публічний GET об'єкта" 403 "$(curl -s -o /dev/null -w '%{http_code}' "https://$BUCKET.s3.$REGION.amazonaws.com/$KEY")"
check "4b PUT без SSE-KMS (LabRole)" denied "$(aws s3api put-object --bucket "$BUCKET" --key "tenants/org-a/nokms" --body /tmp/sb-demo.txt >/dev/null 2>&1 && echo allowed || echo denied)"
if [[ -z "${SKIP_EXPIRY:-}" ]]; then
  echo "… чекаю 305 с на прострочення URL"; sleep 305
  check "4c signed URL після 300 с" 403 "$(curl -s -o /dev/null -w '%{http_code}' "$DL_URL")"
fi

# 5. Аудит
sleep 5
N=$(aws logs filter-log-events --region "$REGION" --log-group-name /aws/lambda/securebox-api \
     --start-time $(( ($(date +%s) - 900) * 1000 )) --filter-pattern '{ $.type = "AUDIT" && $.result = "DENY" }' \
     --query 'events[].eventId' --output text | wc -w)
check "5 DENY-події в CloudWatch Logs (>0)" yes "$([[ "${N:-0}" -gt 0 ]] && echo yes || echo no)"

echo "FILE_ID=$FILE_ID  FAIL=$FAIL"
exit "$FAIL"
