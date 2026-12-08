#!/usr/bin/env bash
# WP1: перевірка розгорнутого стеку securebox-network.
#   tests/wp1/test-network.sh
set -uo pipefail
export AWS_REGION="${AWS_REGION:-us-east-1}" AWS_DEFAULT_REGION="${AWS_REGION:-us-east-1}" AWS_PAGER=""

PASS=0; FAIL=0
ok()   { echo "PASS  $*"; PASS=$((PASS+1)); }
bad()  { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }

exp() { aws cloudformation list-exports --query "Exports[?Name=='$1'].Value | [0]" --output text; }

VPC="$(exp securebox-VpcId)"
SUBNETS="$(exp securebox-PrivateSubnetIds)"
SG="$(exp securebox-LambdaSgId)"

check "export securebox-VpcId"            '[[ "$VPC" == vpc-* ]]'
check "export securebox-PrivateSubnetIds" '[[ "$SUBNETS" == subnet-*,subnet-* ]]'
check "export securebox-LambdaSgId"       '[[ "$SG" == sg-* ]]'

IFS=',' read -r -a SN <<<"$SUBNETS"
AZS="$(aws ec2 describe-subnets --subnet-ids "${SN[@]}" --query 'Subnets[].AvailabilityZone' --output text | tr '\t' '\n' | sort -u | wc -l)"
check "підмережі у 2 різних AZ" '[[ "$AZS" -eq 2 ]]'

PUBIP="$(aws ec2 describe-subnets --subnet-ids "${SN[@]}" --query 'Subnets[?MapPublicIpOnLaunch==`true`] | length(@)' --output text)"
check "MapPublicIpOnLaunch=false" '[[ "$PUBIP" == 0 ]]'

IGW="$(aws ec2 describe-internet-gateways --filters Name=attachment.vpc-id,Values="$VPC" --query 'length(InternetGateways)' --output text)"
check "немає Internet Gateway" '[[ "$IGW" == 0 ]]'

NAT="$(aws ec2 describe-nat-gateways --filter Name=vpc-id,Values="$VPC" Name=state,Values=pending,available --query 'length(NatGateways)' --output text)"
check "немає NAT Gateway" '[[ "$NAT" == 0 ]]'

DEFROUTE="$(aws ec2 describe-route-tables --filters Name=vpc-id,Values="$VPC" \
  --query 'RouteTables[].Routes[?DestinationCidrBlock==`0.0.0.0/0`][] | length(@)' --output text)"
check "немає маршруту 0.0.0.0/0" '[[ "$DEFROUTE" == 0 ]]'

EPS="$(aws ec2 describe-vpc-endpoints --filters Name=vpc-id,Values="$VPC" Name=vpc-endpoint-type,Values=Gateway \
  --query 'VpcEndpoints[].ServiceName' --output text)"
check "gateway endpoint S3"       '[[ "$EPS" == *".s3"* ]]'
check "gateway endpoint DynamoDB" '[[ "$EPS" == *".dynamodb"* ]]'

INGRESS="$(aws ec2 describe-security-groups --group-ids "$SG" --query 'length(SecurityGroups[0].IpPermissions)' --output text)"
check "SG Lambda: вхідних правил немає" '[[ "$INGRESS" == 0 ]]'

EGRESS="$(aws ec2 describe-security-groups --group-ids "$SG" \
  --query 'SecurityGroups[0].IpPermissionsEgress[].[IpProtocol,FromPort,ToPort]' --output text | tr -s '\t' ' ' | sort -u)"
check "SG Lambda: вихідний лише tcp/443" '[[ "$EGRESS" == "tcp 443 443" ]]'

TAG="$(aws ec2 describe-vpcs --vpc-ids "$VPC" --query "Vpcs[0].Tags[?Key=='Project'].Value | [0]" --output text)"
check "тег Project=SecureBox" '[[ "$TAG" == SecureBox ]]'

echo "-----"
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
