#!/usr/bin/env bash
# Lists AWS services on this month's bill that this project does not deploy,
# and shows who called each one, using CloudTrail event history (free).
# Read-only. One Cost Explorer call ($0.01) per run.
# Exit code: 0 if every unexpected service is explained, 1 if something needs a look.
# Usage: AWS_PROFILE=eml scripts/aws-unexpected-services.sh
set -euo pipefail

# Services the Terraform in this repo creates or uses. Update when a stack adds one.
expected=(
  "Amazon Simple Storage Service"
  "AWS Lambda"
  "Amazon Simple Queue Service"
  "Amazon Simple Notification Service"
  "AmazonCloudWatch"
  "Amazon API Gateway"
  "AWS Key Management Service"
  "AWS Cost Explorer"
)

# Callers that are AWS's own services, not people or code.
known_callers=(
  "resource-explorer-2"
)

# Bill name -> CloudTrail event source prefix, for services likely to show up.
declare -A event_source=(
  ["AWS Secrets Manager"]=secretsmanager
  ["AWS Glue"]=glue
  ["AWS Systems Manager"]=ssm
  ["AWS Config"]=config
  ["AWS Step Functions"]=states
  ["Amazon DynamoDB"]=dynamodb
  ["Amazon Relational Database Service"]=rds
  ["Amazon Elastic Compute Cloud - Compute"]=ec2
  ["EC2 - Other"]=ec2
  ["Amazon Virtual Private Cloud"]=ec2
  ["Amazon EC2 Container Registry (ECR)"]=ecr
  ["Amazon Elastic Container Service"]=ecs
  ["Amazon Bedrock"]=bedrock
  ["Amazon Route 53"]=route53
  ["Amazon CloudFront"]=cloudfront
  ["Amazon GuardDuty"]=guardduty
)

today=$(date -u +%F)
start=$(date -u +%Y-%m-01)
[[ "$start" == "$today" ]] && start=$(date -u -d "$today -1 month" +%Y-%m-01)

services=$(aws ce get-cost-and-usage \
  --time-period "Start=$start,End=$today" \
  --granularity MONTHLY --metrics UnblendedCost \
  --group-by Type=DIMENSION,Key=SERVICE \
  --query 'ResultsByTime[].Groups[].Keys[0]' --output text | tr '\t' '\n' | sort -u)

needs_review=0
found=0
while IFS= read -r svc; do
  [[ -z "$svc" ]] && continue
  printf '%s\n' "${expected[@]}" | grep -qxF "$svc" && continue
  found=1
  echo "Not deployed by this project: $svc"

  source_prefix=${event_source[$svc]:-}
  if [[ -z "$source_prefix" ]]; then
    echo "  No CloudTrail mapping for this service. Check it in the console."
    needs_review=1
    continue
  fi

  callers=$(aws cloudtrail lookup-events \
    --lookup-attributes "AttributeKey=EventSource,AttributeValue=$source_prefix.amazonaws.com" \
    --start-time "$start" --max-results 50 --output json |
    jq -r '.Events[] | [(.Username // "unknown"), .EventName] | @tsv' |
    sort | uniq -c | sort -rn)

  if [[ -z "$callers" ]]; then
    echo "  No calls in CloudTrail since $start (charge may be from last month or a background task)."
    continue
  fi

  while read -r count user event; do
    if printf '%s\n' "${known_callers[@]}" | grep -qxF "$user"; then
      note="known AWS service"
    else
      note="REVIEW"
      needs_review=1
    fi
    printf "  %-30s %-30s x%-4s %s\n" "$user" "$event" "$count" "$note"
  done <<<"$callers"
done <<<"$services"

if [[ $found -eq 0 ]]; then
  echo "Every service on the bill since $start is one this project deploys."
fi
exit "$needs_review"
