#!/usr/bin/env bash
# Поточний 6-значний код MFA демо-користувача (секрет з ~/.securebox/totp/<user>, створений identity/setup-mfa.sh).
#   bash web/totp.sh alice
#   bash web/totp.sh alice --watch     # оновлювати кожні 30 с
set -euo pipefail
USER_NAME="${1:?usage: web/totp.sh <alice|bob|carol|dave> [--watch]}"
SECRET_FILE="${SECUREBOX_HOME:-$HOME/.securebox}/totp/$USER_NAME"
[[ -f "$SECRET_FILE" ]] || { echo "немає $SECRET_FILE: спершу bash identity/setup-mfa.sh $USER_NAME" >&2; exit 2; }
command -v oathtool >/dev/null || { echo "встановіть oathtool: sudo dnf install -y oathtool" >&2; exit 2; }
show() { printf '%s  %s  (ще %2d с)\n' "$USER_NAME" "$(oathtool --totp -b "$(tr -d '\r\n' < "$SECRET_FILE")")" $(( 30 - $(date +%s) % 30 )); }
if [[ "${2:-}" == "--watch" ]]; then while true; do show; sleep $(( 30 - $(date +%s) % 30 )); done; else show; fi
