#!/usr/bin/env bash
# Checks the WP3 package end to end. Read only, changes nothing.
set -uo pipefail
fail=0
ok ()  { echo "  OK   $1"; }
bad () { echo "  FAIL $1"; fail=1; }

echo "1. credentials and variables"
aws sts get-caller-identity >/dev/null 2>&1 && ok "lab session is alive" || bad "lab session expired"
source identity/env.sh >/dev/null 2>&1
[ -n "${USER_POOL_ID:-}" ] && ok "pool $USER_POOL_ID" || bad "USER_POOL_ID is empty"
[ -n "${CLIENT_ID:-}" ]    && ok "client $CLIENT_ID"  || bad "CLIENT_ID is empty"
[ -n "${TABLE_NAME:-}" ]   && ok "table $TABLE_NAME"  || bad "TABLE_NAME is empty"

echo "2. contract exports"
for n in securebox-UserPoolId securebox-UserPoolArn \
         securebox-UserPoolClientId securebox-JwtIssuer; do
  v=$(aws cloudformation list-exports --query "Exports[?Name=='$n'].Value" --output text 2>/dev/null)
  [ -n "$v" ] && ok "$n" || bad "$n is missing"
done

echo "3. users, tenants, groups"
check_user () {
  local u="$1" want_t="$2" want_g="$3" t g
  t=$(aws cognito-idp admin-get-user --user-pool-id "$USER_POOL_ID" --username "$u" \
      --query "UserAttributes[?Name=='custom:tenant_id'].Value" --output text 2>/dev/null)
  g=$(aws cognito-idp admin-list-groups-for-user --user-pool-id "$USER_POOL_ID" --username "$u" \
      --query 'Groups[].GroupName' --output text 2>/dev/null)
  [ "$t" = "$want_t" ] && ok "$u tenant=$t" || bad "$u tenant=$t, expected $want_t"
  [[ "$g" == *"$want_g"* ]] && ok "$u group=$g" || bad "$u group=$g, expected $want_g"
}
check_user alice org-a tenant-admin
check_user bob   org-a member
check_user carol org-b tenant-admin
check_user dave  org-b member

echo "4. MFA"
for u in alice bob carol dave; do
  m=$(aws cognito-idp admin-get-user --user-pool-id "$USER_POOL_ID" --username "$u" \
      --query 'UserMFASettingList' --output text 2>/dev/null)
  [ "$m" = "SOFTWARE_TOKEN_MFA" ] && ok "$u" || bad "$u MFA=$m"
done

echo "5. USER# records"
for t in org-a org-b; do
  c=$(aws dynamodb query --table-name "$TABLE_NAME" \
      --key-condition-expression "PK = :pk AND begins_with(SK, :sk)" \
      --expression-attribute-values "{\":pk\":{\"S\":\"TENANT#$t\"},\":sk\":{\"S\":\"USER#\"}}" \
      --query 'Count' --output text 2>/dev/null)
  [ "$c" = "2" ] && ok "$t has $c records" || bad "$t has $c records, expected 2"
done

echo "6. local secrets"
SB="${SECUREBOX_HOME:-$HOME/.securebox}"
for u in alice bob carol dave; do
  [ -s "$SB/totp/$u" ]      && ok "totp/$u"      || bad "totp/$u is missing"
  [ -s "$SB/passwords/$u" ] && ok "passwords/$u" || bad "passwords/$u is missing"
done

echo "7. token claims"
tok=$(bash contracts/tools/get-token.sh alice 2>/dev/null)
if [ -z "$tok" ]; then
  bad "no token"
else
  ok "token received"
  c=$(bash identity/decode-jwt.sh "$tok")
  [ "$(echo "$c" | jq -r '."custom:tenant_id"')" = "org-a" ] && ok "custom:tenant_id=org-a" || bad "no custom:tenant_id"
  [ "$(echo "$c" | jq -r '."cognito:username"')" = "alice" ] && ok "cognito:username=alice" || bad "wrong username"
  [ "$(echo "$c" | jq -r '.token_use')" = "id" ] && ok "token_use=id" || bad "not an ID token"
  echo "$c" | jq -r '.amr | join(",")' | grep -q mfa && ok "amr has mfa" || bad "signed in without MFA"
fi

echo
[ "$fail" -eq 0 ] && echo "WP3: ALL GREEN" || echo "WP3: FAILURES ABOVE"
exit $fail
