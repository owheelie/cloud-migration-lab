#!/usr/bin/env bash
# Shows which project resources carry the Project and Component tags, and finds
# anything in the account that has no Project tag and is not an AWS default.
# Read-only and free: uses the tagging API, Resource Explorer, EC2, KMS and IAM reads.
# Exit code: 0 if everything is tagged or explained, 1 if something needs a look.
# Usage: AWS_PROFILE=eml scripts/aws-tag-coverage.sh
set -euo pipefail

project=cloud-migration-lab
role_prefix=cml-

# Resources AWS creates in every account, and parts of tagged resources that
# cannot take tags themselves. Matched against the full ARN.
ignore_patterns=(
  ':apprunner:[^:]*:[0-9]*:autoscalingconfiguration/DefaultConfiguration/'
  ':athena:[^:]*:[0-9]*:(datacatalog/AwsDataCatalog|workgroup/primary)$'
  ':elasticache:[^:]*:[0-9]*:(user:default(\.iam-user)?|usergroup:default\.iam-user-group)$'
  ':events:[^:]*:[0-9]*:event-bus/default$'
  ':memorydb:[^:]*:[0-9]*:(acl/open-access|parametergroup/default\..*|user/default)$'
  ':resource-explorer-2:'
  ':scheduler:[^:]*:[0-9]*:schedule-group/default$'
  ':xray:[^:]*:[0-9]*:(group|sampling-rule)/Default$'
  ':lambda:[^:]*:[0-9]*:function:[^:]+:(\$LATEST|[0-9]+)$'
  ':apigateway:[^:]*::/apis/[^/]+/(routes|integrations|stages)/'
)

echo "Tagged with Project=$project, by component:"
aws resourcegroupstaggingapi get-resources --tag-filters "Key=Project,Values=$project" \
  --query 'ResourceTagMappingList[].[Tags[?Key==`Component`].Value|[0], ResourceARN]' \
  --output text | sort | awk -F'\t' '
    $1 != last { if (last != "") print ""; printf "  %s\n", ($1 == "None" ? "(no Component tag)" : $1); last = $1 }
    { printf "    %s\n", $2; n++ }
    END { printf "\n  %d resources\n", n }'
echo

# IDs of everything that belongs to the default VPC, which AWS creates and owns.
default_vpc=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true \
  --query 'Vpcs[0].VpcId' --output text)
default_ids=""
if [[ "$default_vpc" != "None" ]]; then
  f="Name=vpc-id,Values=$default_vpc"
  default_ids=$(
    {
      echo "$default_vpc"
      aws ec2 describe-vpcs --vpc-ids "$default_vpc" --query 'Vpcs[].DhcpOptionsId' --output text
      aws ec2 describe-subnets --filters "$f" --query 'Subnets[].SubnetId' --output text
      aws ec2 describe-route-tables --filters "$f" --query 'RouteTables[].RouteTableId' --output text
      aws ec2 describe-network-acls --filters "$f" --query 'NetworkAcls[].NetworkAclId' --output text
      aws ec2 describe-security-groups --filters "$f" --query 'SecurityGroups[].GroupId' --output text
      aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$default_vpc" \
        --query 'InternetGateways[].InternetGatewayId' --output text
      sgs=$(aws ec2 describe-security-groups --filters "$f" --query 'SecurityGroups[].GroupId' --output text)
      for sg in $sgs; do
        aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$sg" \
          --query 'SecurityGroupRules[].SecurityGroupRuleId' --output text
      done
    } | tr '\t' '\n' | grep -v '^$' | sort -u || true
  )
fi

echo "Resources without a Project tag that are not AWS defaults:"
needs_review=0
untagged=$(aws resource-explorer-2 search --query-string="-tag.key:Project" --max-results 1000 \
  --query 'Resources[].Arn' --output text | tr '\t' '\n' | grep -v '^$' | sort || true)

while IFS= read -r arn; do
  [[ -z "$arn" ]] && continue
  skip=0
  for p in "${ignore_patterns[@]}"; do
    if [[ "$arn" =~ $p ]]; then skip=1; break; fi
  done
  [[ $skip -eq 1 ]] && continue

  if [[ "$arn" == arn:aws:ec2:* ]] && grep -qxF "${arn##*/}" <<<"$default_ids"; then
    continue
  fi
  if [[ "$arn" == arn:aws:kms:* ]]; then
    manager=$(aws kms describe-key --key-id "$arn" --query 'KeyMetadata.KeyManager' --output text)
    [[ "$manager" == "AWS" ]] && continue
  fi

  echo "  REVIEW  $arn"
  needs_review=1
done <<<"$untagged"
[[ $needs_review -eq 0 ]] && echo "  None"
echo

echo "IAM roles starting with $role_prefix (IAM is global, so checked separately):"
roles=$(aws iam list-roles --query "Roles[?starts_with(RoleName, '$role_prefix')].RoleName" \
  --output text | tr '\t' '\n' | grep -v '^$' || true)
if [[ -z "$roles" ]]; then
  echo "  None found"
fi
while IFS= read -r role; do
  [[ -z "$role" ]] && continue
  tag=$(aws iam list-role-tags --role-name "$role" \
    --query "Tags[?Key=='Project'].Value | [0]" --output text)
  if [[ "$tag" == "$project" ]]; then
    printf "  ok      %s\n" "$role"
  else
    printf "  REVIEW  %s (Project tag: %s)\n" "$role" "$tag"
    needs_review=1
  fi
done <<<"$roles"

exit "$needs_review"
