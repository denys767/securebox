#!/usr/bin/env bash
# Creates the four demo users in Cognito and their USER# records in DynamoDB.
# Can be run many times.
set -euo pipefail

: "${USER_POOL_ID:?run: source identity/env.sh}"
: "${TABLE_NAME:?run: source identity/env.sh}"

PASS='SecureBox#Demo2026!'
SB_HOME="${SECUREBOX_HOME:-$HOME/.securebox}"
mkdir -p "$SB_HOME/passwords"

seed () {
  local user="$1" email="$2" tenant="$3" group="$4" role="$5"

  if aws cognito-idp admin-get-user \
       --user-pool-id "$USER_POOL_ID" --username "$user" >/dev/null 2>&1; then
    aws cognito-idp admin-update-user-attributes \
      --user-pool-id "$USER_POOL_ID" --username "$user" \
      --user-attributes \
          Name=email,Value="$email" \
          Name=email_verified,Value=true \
          Name=custom:tenant_id,Value="$tenant"
  else
    aws cognito-idp admin-create-user \
      --user-pool-id "$USER_POOL_ID" --username "$user" \
      --message-action SUPPRESS \
      --user-attributes \
          Name=email,Value="$email" \
          Name=email_verified,Value=true \
          Name=custom:tenant_id,Value="$tenant" \
      >/dev/null
  fi

  aws cognito-idp admin-set-user-password \
    --user-pool-id "$USER_POOL_ID" --username "$user" \
    --password "$PASS" --permanent

  aws cognito-idp admin-add-user-to-group \
    --user-pool-id "$USER_POOL_ID" --username "$user" --group-name "$group"

  printf '%s' "$PASS" > "$SB_HOME/passwords/$user"
  chmod 600 "$SB_HOME/passwords/$user"

  local sub
  sub=$(aws cognito-idp admin-get-user \
    --user-pool-id "$USER_POOL_ID" --username "$user" \
    --query "UserAttributes[?Name=='sub'].Value" --output text)

  aws dynamodb put-item --table-name "$TABLE_NAME" --item "{
    \"PK\":    {\"S\": \"TENANT#$tenant\"},
    \"SK\":    {\"S\": \"USER#$sub\"},
    \"email\": {\"S\": \"$email\"},
    \"role\":  {\"S\": \"$role\"}
  }"

  echo "$user tenant=$tenant group=$group"
}

seed alice alice@org-a.example org-a tenant-admin tenant-admin
seed bob   bob@org-a.example   org-a member       member
seed carol carol@org-b.example org-b tenant-admin tenant-admin
seed dave  dave@org-b.example  org-b member       member
