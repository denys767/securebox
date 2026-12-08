#!/usr/bin/env bash
# Отримати JWT (ID token) користувача SecureBox для будь-якого пулу за контрактом.
#
#   contracts/tools/get-token.sh <alice|bob|carol|dave>      -> друкує ID token
#   contracts/tools/get-token.sh --init-stub-users            -> задає постійний пароль 4 користувачам (лише пул-заглушка!)
#
# Пароль:      $SECUREBOX_PASSWORD або файл ~/.securebox/passwords/<user>
# TOTP-секрет: $SECUREBOX_TOTP_SECRET або файл ~/.securebox/totp/<user>  (base32, від identity/seed-users.sh)
# Пул і клієнт читаються з exports securebox-UserPoolId / securebox-UserPoolClientId.
# Нічого з ~/.securebox у Git не потрапляє.
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
SB_HOME="${SECUREBOX_HOME:-$HOME/.securebox}"

export_value() {
  aws cloudformation list-exports --region "$REGION" \
    --query "Exports[?Name=='$1'].Value | [0]" --output text
}

POOL_ID="$(export_value securebox-UserPoolId)"
CLIENT_ID="$(export_value securebox-UserPoolClientId)"
if [[ -z "$POOL_ID" || "$POOL_ID" == "None" ]]; then
  echo "export securebox-UserPoolId не знайдено: розгорніть identity або заглушку" >&2; exit 2
fi

password_for() {
  if [[ -n "${SECUREBOX_PASSWORD:-}" ]]; then printf '%s' "$SECUREBOX_PASSWORD"
  elif [[ -f "$SB_HOME/passwords/$1" ]]; then tr -d '\r\n' < "$SB_HOME/passwords/$1"
  else echo "немає пароля для $1 (SECUREBOX_PASSWORD або $SB_HOME/passwords/$1)" >&2; exit 2; fi
}

totp_now() {  # $1 = base32 secret
  if command -v oathtool >/dev/null 2>&1; then oathtool --totp -b "$1"; return; fi
  local py; py="$(command -v python3 || command -v python)"
  "$py" - "$1" <<'PY'
import base64, hmac, hashlib, struct, sys, time
s = sys.argv[1].strip().replace(' ', '').upper()
s += '=' * (-len(s) % 8)
key = base64.b32decode(s)
c = struct.pack('>Q', int(time.time()) // 30)
h = hmac.new(key, c, hashlib.sha1).digest()
o = h[-1] & 0x0F
print('%06d' % ((struct.unpack('>I', h[o:o+4])[0] & 0x7FFFFFFF) % 1000000))
PY
}

if [[ "${1:-}" == "--init-stub-users" ]]; then
  PW="$(password_for alice)"
  for u in alice bob carol dave; do
    aws cognito-idp admin-set-user-password --region "$REGION" --user-pool-id "$POOL_ID" \
      --username "$u" --password "$PW" --permanent
    echo "пароль задано: $u" >&2
  done
  exit 0
fi

USER_NAME="${1:?usage: get-token.sh <alice|bob|carol|dave> | --init-stub-users}"
PW="$(password_for "$USER_NAME")"

RESP="$(aws cognito-idp initiate-auth --region "$REGION" --client-id "$CLIENT_ID" \
  --auth-flow USER_PASSWORD_AUTH \
  --auth-parameters "USERNAME=$USER_NAME,PASSWORD=$PW" --output json)"

CHALLENGE="$(jq -r '.ChallengeName // empty' <<<"$RESP")"
if [[ "$CHALLENGE" == "SOFTWARE_TOKEN_MFA" ]]; then
  SECRET="${SECUREBOX_TOTP_SECRET:-}"
  [[ -z "$SECRET" && -f "$SB_HOME/totp/$USER_NAME" ]] && SECRET="$(tr -d '\r\n' < "$SB_HOME/totp/$USER_NAME")"
  [[ -z "$SECRET" ]] && { echo "потрібен TOTP: $SB_HOME/totp/$USER_NAME" >&2; exit 2; }
  RESP="$(aws cognito-idp respond-to-auth-challenge --region "$REGION" --client-id "$CLIENT_ID" \
    --challenge-name SOFTWARE_TOKEN_MFA --session "$(jq -r .Session <<<"$RESP")" \
    --challenge-responses "USERNAME=$USER_NAME,SOFTWARE_TOKEN_MFA_CODE=$(totp_now "$SECRET")" --output json)"
elif [[ -n "$CHALLENGE" ]]; then
  echo "неочікуваний challenge: $CHALLENGE (для NEW_PASSWORD_REQUIRED задайте постійний пароль)" >&2; exit 3
fi

jq -r '.AuthenticationResult.IdToken' <<<"$RESP"
