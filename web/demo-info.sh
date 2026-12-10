#!/usr/bin/env bash
# Друкує налаштування для web/index.html: API URL, App client ID і готове посилання.
#   bash web/demo-info.sh
set -euo pipefail
REGION="${AWS_REGION:-us-east-1}"
exp() { aws cloudformation list-exports --region "$REGION" --query "Exports[?Name=='$1'].Value | [0]" --output text; }
API="$(exp securebox-ApiUrl)"; API="${API%/}"
CLIENT="$(exp securebox-UserPoolClientId)"
echo "API URL:        $API"
echo "App client ID:  $CLIENT"
echo "Регіон:         $REGION"
echo
echo "Додайте до адреси сторінки (після index.html):"
echo "#api=$API&client=$CLIENT&region=$REGION"
