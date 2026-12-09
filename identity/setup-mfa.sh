#!/usr/bin/env bash
# Enrolls one user in TOTP MFA and saves the secret where get-token.sh looks for it.
set -euo pipefail

: "${CLIENT_ID:?run: source identity/env.sh}"
: "${USER_POOL_ID:?run: source identity/env.sh}"

USER="${1:?usage: setup-mfa.sh <alice|bob|carol|dave>}"
PASS='SecureBox#Demo2026!'
SB_HOME="${SECUREBOX_HOME:-$HOME/.securebox}"
mkdir -p "$SB_HOME/totp"

R1=$(aws cognito-idp initiate-auth \
  --auth-flow USER_PASSWORD_AUTH \
  --client-id "$CLIENT_ID" \
  --auth-parameters "{\"USERNAME\":\"$USER\",\"PASSWORD\":\"$PASS\"}")

CHALLENGE=$(echo "$R1" | jq -r '.ChallengeName // "none"')

if [ "$CHALLENGE" = "SOFTWARE_TOKEN_MFA" ]; then
  if [ -s "$SB_HOME/totp/$USER" ]; then
    echo "$USER already enrolled"
    exit 0
  fi
  echo "$USER is enrolled in Cognito but the local secret is missing" >&2
  echo "delete the user, then run seed-users.sh and this script again" >&2
  exit 2
fi

if [ "$CHALLENGE" != "MFA_SETUP" ]; then
  echo "$USER: expected MFA_SETUP, got $CHALLENGE" >&2
  exit 1
fi

SESSION=$(echo "$R1" | jq -r .Session)
R2=$(aws cognito-idp associate-software-token --session "$SESSION")
SECRET=$(echo "$R2" | jq -r .SecretCode)

printf '%s' "$SECRET" > "$SB_HOME/totp/$USER"
chmod 600 "$SB_HOME/totp/$USER"

aws cognito-idp verify-software-token \
  --session "$(echo "$R2" | jq -r .Session)" \
  --user-code "$(oathtool --totp --base32 "$SECRET")" \
  --friendly-device-name securebox-demo \
  --query Status --output text >/dev/null

aws cognito-idp admin-set-user-mfa-preference \
  --user-pool-id "$USER_POOL_ID" --username "$USER" \
  --software-token-mfa-settings Enabled=true,PreferredMfa=true

echo "$USER enrolled"
command -v qrencode >/dev/null && \
  qrencode -t ANSIUTF8 "otpauth://totp/SecureBox:$USER?secret=$SECRET&issuer=SecureBox" || true
