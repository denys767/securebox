#!/usr/bin/env bash
# Loads stack exports into shell variables. Use: source identity/env.sh

export_val () {
  aws cloudformation list-exports --query "Exports[?Name=='$1'].Value" --output text
}

export USER_POOL_ID=$(export_val securebox-UserPoolId)
export CLIENT_ID=$(export_val securebox-UserPoolClientId)
export ISSUER=$(export_val securebox-JwtIssuer)
export TABLE_NAME=$(export_val securebox-TableName)
export ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
export LAB_ROLE_ARN=$(aws iam get-role --role-name LabRole --query Role.Arn --output text)

echo "pool=$USER_POOL_ID"
echo "client=$CLIENT_ID"
echo "table=$TABLE_NAME"
