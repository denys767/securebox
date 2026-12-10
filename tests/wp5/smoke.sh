#!/usr/bin/env bash
# Run in the Learner Lab after deploying WP5 with the data and app stubs.
# Use the default DeniedEventsThreshold=1.
# Usage: bash tests/wp5/smoke.sh
set -uo pipefail

region=${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}
monitoring_stack=${WP5_MONITORING_STACK:-securebox-monitoring}
protected='{"BlockPublicAcls":true,"IgnorePublicAcls":true,"BlockPublicPolicy":true,"RestrictPublicBuckets":true}'
bpa_settings='IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true'

aws_cli() {
  aws "$@" --region "$region" --output json --no-cli-pager \
    --cli-connect-timeout 5 --cli-read-timeout 15
}

error() {
  printf '%s\n' "$*" >&2
  return 1
}

preflight() {
  local account_json exports stack_resources
  command -v aws >/dev/null && command -v jq >/dev/null ||
    { error 'AWS CLI and jq are required.'; return 1; }

  account_json=$(aws_cli sts get-caller-identity) || return 1
  account=$(jq -er '.Account | select(test("^[0-9]{12}$"))' <<< "$account_json") || return 1
  exports=$(aws_cli cloudformation list-exports) || return 1
  bucket=$(jq -er '.Exports[] | select(.Name == "securebox-FilesBucketName").Value' <<< "$exports") ||
    { error 'The data stub export securebox-FilesBucketName is missing.'; return 1; }
  log_group=$(jq -er '.Exports[] | select(.Name == "securebox-AuditLogGroupName").Value' <<< "$exports") ||
    { error 'The app stub export securebox-AuditLogGroupName is missing.'; return 1; }
  if [ "$bucket" != "securebox-stub-files-$account" ] || [ "$log_group" != /aws/lambda/securebox-api ] ||
    ! jq -e 'any(.Exports[]; .Name == "securebox-ApiUrl" and .Value == "https://stub.invalid")' \
      <<< "$exports" >/dev/null; then
    error 'This test requires the SecureBox data and app stubs in the current account and region.'
    return 1
  fi

  stack_resources=$(aws_cli cloudformation list-stack-resources --stack-name "$monitoring_stack") ||
    return 1
  alarm=$(stack_resource AccessDeniedAlarm <<< "$stack_resources") || return 1
  topic=$(stack_resource AlertsTopic <<< "$stack_resources") || return 1
  remediator=$(stack_resource RemediatePublicAccess <<< "$stack_resources") || return 1
}

stack_resource() {
  jq -er --arg id "$1" \
    '.StackResourceSummaries[] | select(.LogicalResourceId == $id).PhysicalResourceId' ||
    error "Resource $1 is missing from $monitoring_stack."
}

test_denial_alert() {
  local alarm_config started timestamp stream events response history evidence deadline
  alarm_config=$(aws_cli cloudwatch describe-alarms --alarm-names "$alarm") || return 1
  if ! jq -e --arg topic "$topic" '
    any(.MetricAlarms[];
      .StateValue == "OK" and .Threshold == 1 and .ActionsEnabled
      and (.AlarmActions | index($topic) != null))
  ' <<< "$alarm_config" >/dev/null; then
    error "Expected $alarm to be OK with threshold 1 and its SNS action enabled."
    return 1
  fi

  stream="wp5-smoke-$(date -u +%Y%m%dT%H%M%SZ)-$$-$RANDOM"
  aws_cli logs create-log-stream --log-group-name "$log_group" --log-stream-name "$stream" || return 1
  started=$(date -u +%FT%TZ) || return 1
  timestamp=$(date -u +%s%3N) || return 1
  events=$(jq -cn --arg id "$stream" --arg ts "$started" --argjson ms "$timestamp" '
    [{
      timestamp: $ms,
      message: ({
        type: "AUDIT", ts: $ts, request_id: $id, actor_sub: null, actor_tenant: null,
        action: "ACCESS_DENIED", file_id: null, target_user: null, result: "DENY",
        reason: "SMOKE_TEST", source_ip: null
      } | tojson)
    }]
  ') || return 1
  response=$(aws_cli logs put-log-events --log-group-name "$log_group" \
    --log-stream-name "$stream" --log-events "$events") || return 1
  jq -e '.rejectedLogEventsInfo == null' <<< "$response" >/dev/null ||
    { error "CloudWatch Logs rejected the event in $stream."; return 1; }

  printf 'Waiting for %s and SNS after test event %s.\n' "$alarm" "$stream"
  deadline=$((SECONDS + 240))
  while [ "$SECONDS" -lt "$deadline" ]; do
    history=$(aws_cli cloudwatch describe-alarm-history --alarm-name "$alarm" --start-date "$started") ||
      return 1
    if evidence=$(jq -er --arg topic "$topic" '
      .AlarmHistoryItems as $history
      | first($history[] | select(
          .HistoryItemType == "StateUpdate"
          and ((try (.HistoryData | fromjson) catch {}) | .newState.stateValue) == "ALARM"
        )) as $alarm
      | first($history[] | select(
          .HistoryItemType == "Action" and .Timestamp >= $alarm.Timestamp
          and .HistorySummary == ("Successfully executed action " + $topic)
        ))
      | "ALARM at \($alarm.Timestamp), SNS action at \(.Timestamp)"
    ' <<< "$history"); then
      printf '%s\n' "$evidence"
      return 0
    fi
    sleep 5
  done
  error "No new ALARM transition and successful SNS action found for $alarm within 240 seconds."
}

has_full_bpa() {
  aws_cli s3api get-public-access-block --bucket "$bucket" --expected-bucket-owner "$account" \
    --query PublicAccessBlockConfiguration |
    jq -e --argjson expected "$protected" '. == $expected' >/dev/null
}

set_bpa() {
  aws_cli s3api put-public-access-block --bucket "$bucket" --expected-bucket-owner "$account" \
    --public-access-block-configuration "BlockPublicAcls=$1,$bpa_settings"
}

restore_bpa() {
  local attempt
  printf 'Restoring all four Block Public Access settings on %s.\n' "$bucket" >&2
  for attempt in 1 2 3; do
    if set_bpa true && has_full_bpa; then
      return
    fi
    sleep 2
  done
  printf 'Could not confirm restoration of Block Public Access on %s. Check it in S3 immediately.\n' \
    "$bucket" >&2
}

test_bpa_remediation() (
  local ownership started deadline response evidence actor
  ownership=$(aws_cli s3api get-bucket-ownership-controls --bucket "$bucket" \
    --expected-bucket-owner "$account") || return 1
  jq -e '.OwnershipControls.Rules == [{"ObjectOwnership":"BucketOwnerEnforced"}]' \
    <<< "$ownership" >/dev/null ||
    { error "Expected BucketOwnerEnforced on $bucket."; return 1; }
  has_full_bpa ||
    { error "Expected all four Block Public Access settings on $bucket to be true."; return 1; }

  started=$(date -u +%FT%TZ) || return 1
  trap restore_bpa EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  set_bpa false || return 1
  printf 'Waiting for automatic restoration of Block Public Access on %s.\n' "$bucket"

  deadline=$((SECONDS + 120))
  while ! has_full_bpa; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      error "Block Public Access did not return to all true within 120 seconds."
      return 1
    fi
    sleep 5
  done
  actor="arn:aws:sts::$account:assumed-role/LabRole/$remediator"
  printf 'Block Public Access is restored. Waiting for the CloudTrail record from %s.\n' "$remediator"
  deadline=$((SECONDS + 600))
  while [ "$SECONDS" -lt "$deadline" ]; do
    response=$(aws_cli cloudtrail lookup-events --start-time "$started" \
      --lookup-attributes AttributeKey=EventName,AttributeValue=PutBucketPublicAccessBlock) || return 1
    if evidence=$(jq -er --arg bucket "$bucket" --arg actor "$actor" --argjson expected "$protected" '
      first(.Events[].CloudTrailEvent | fromjson | select(
        .eventSource == "s3.amazonaws.com" and .errorCode == null
        and .userIdentity.arn == $actor and .requestParameters.bucketName == $bucket
        and ((.requestParameters.PublicAccessBlockConfiguration
          // .requestParameters.publicAccessBlockConfiguration // {}) | contains($expected))
      ))
      | "\(.eventTime) CloudTrail event \(.eventID)"
    ' <<< "$response"); then
      has_full_bpa || return 1
      trap - EXIT
      printf '%s\n' "$evidence"
      return 0
    fi
    sleep 15
  done
  error "CloudTrail did not confirm that $remediator restored Block Public Access within 600 seconds."
)

if ! preflight; then
  printf 'FAIL  Denial alert (preflight)\nFAIL  S3 Block Public Access remediation (preflight)\n'
  exit 1
fi

status=0
if test_denial_alert; then
  printf 'PASS  Denial alert\n'
else
  printf 'FAIL  Denial alert\n'
  status=1
fi
if test_bpa_remediation; then
  printf 'PASS  S3 Block Public Access remediation\n'
else
  printf 'FAIL  S3 Block Public Access remediation\n'
  status=1
fi
exit "$status"
