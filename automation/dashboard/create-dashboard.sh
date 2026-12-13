#!/usr/bin/env bash
# Створює CloudWatch-дашборд securebox-health після повного розгортання.
#   bash automation/dashboard/create-dashboard.sh
set -euo pipefail
R="${AWS_REGION:-us-east-1}"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
API_ID=$(aws cloudformation list-exports --region "$R" --query "Exports[?Name=='securebox-ApiUrl'].Value" --output text | cut -d/ -f3 | cut -d. -f1)
API=$(aws apigateway get-rest-api --region "$R" --rest-api-id "$API_ID" --query name --output text)
ALARM="arn:aws:cloudwatch:$R:$ACCOUNT:alarm:securebox-monitoring-access-denied"
BODY=$(mktemp)
cat > "$BODY" << JSON
{"widgets":[
 {"type":"alarm","x":0,"y":0,"width":24,"height":2,"properties":{"title":"Alarms","alarms":["$ALARM"]}},
 {"type":"metric","x":0,"y":2,"width":12,"height":6,"properties":{"title":"API requests and errors","region":"$R","stat":"Sum","period":300,"metrics":[
   ["AWS/ApiGateway","Count","ApiName","$API","Stage","prod"],
   ["AWS/ApiGateway","4XXError","ApiName","$API","Stage","prod"],
   ["AWS/ApiGateway","5XXError","ApiName","$API","Stage","prod"]]}},
 {"type":"metric","x":12,"y":2,"width":12,"height":6,"properties":{"title":"API latency p90, ms","region":"$R","stat":"p90","period":300,"metrics":[
   ["AWS/ApiGateway","Latency","ApiName","$API","Stage","prod"]]}},
 {"type":"metric","x":0,"y":8,"width":12,"height":6,"properties":{"title":"Lambda securebox-api","region":"$R","stat":"Sum","period":300,"metrics":[
   ["AWS/Lambda","Invocations","FunctionName","securebox-api"],
   ["AWS/Lambda","Errors","FunctionName","securebox-api"],
   ["AWS/Lambda","Throttles","FunctionName","securebox-api"]]}},
 {"type":"metric","x":12,"y":8,"width":12,"height":6,"properties":{"title":"Lambda duration p95, ms","region":"$R","stat":"p95","period":300,"metrics":[
   ["AWS/Lambda","Duration","FunctionName","securebox-api"]]}},
 {"type":"metric","x":0,"y":14,"width":12,"height":6,"properties":{"title":"DynamoDB securebox-files","region":"$R","stat":"Sum","period":300,"metrics":[
   ["AWS/DynamoDB","ConsumedReadCapacityUnits","TableName","securebox-files"],
   ["AWS/DynamoDB","ConsumedWriteCapacityUnits","TableName","securebox-files"]]}},
 {"type":"metric","x":12,"y":14,"width":12,"height":6,"properties":{"title":"Access denials (audit)","region":"$R","stat":"Sum","period":60,"metrics":[
   ["SecureBox/Monitoring","AccessDeniedCount"]]}}]}
JSON
aws cloudwatch put-dashboard --region "$R" --dashboard-name securebox-health --dashboard-body "file://$BODY"
rm -f "$BODY"
echo "CloudWatch → Dashboards → securebox-health"
