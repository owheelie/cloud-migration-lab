#!/usr/bin/env bash
# Month-to-date AWS costs for this account, by service and by usage type.
# Credits are left out, so the numbers are what you would pay without the Free plan.
# Read-only. Cost Explorer charges $0.01 per call; a full run makes 3 calls.
# Usage: AWS_PROFILE=eml scripts/aws-costs.sh
set -euo pipefail

today=$(date -u +%F)
start=$(date -u +%Y-%m-01)
if [[ "$start" == "$today" ]]; then
  # First day of the month has no data yet, so report last month instead.
  start=$(date -u -d "$today -1 month" +%Y-%m-01)
fi
next_month=$(date -u -d "$(date -u +%Y-%m-01) +1 month" +%F)
no_credits='{"Not":{"Dimensions":{"Key":"RECORD_TYPE","Values":["Credit"]}}}'

# Cost per value of one dimension (SERVICE, USAGE_TYPE), tab separated.
costs_by() {
  aws ce get-cost-and-usage \
    --time-period "Start=$start,End=$today" \
    --granularity MONTHLY --metrics UnblendedCost \
    --filter "$no_credits" \
    --group-by "Type=DIMENSION,Key=$1" \
    --query 'ResultsByTime[].Groups[].[Keys[0],Metrics.UnblendedCost.Amount]' \
    --output text
}

# Sum by name, sort by cost, print the top N rows and their total.
print_top() {
  awk -F'\t' '{ sum[$1] += $2 } END { for (k in sum) printf "%s\t%.10f\n", k, sum[k] }' |
    sort -t$'\t' -k2 -gr | head -n "$1" |
    awk -F'\t' '{ printf "  %-50s $%11.6f\n", $1, $2; total += $2 }
                END { printf "  %-50s $%11.6f\n", "Total", total }'
}

echo "AWS costs from $start to $today (UTC, credits excluded, about a day behind)"
echo
echo "By service:"
costs_by SERVICE | print_top 50
echo
echo "Top 10 usage types (what is actually being charged):"
costs_by USAGE_TYPE | print_top 10
echo
echo "Forecast for the rest of the month:"
if forecast=$(aws ce get-cost-forecast \
  --time-period "Start=$today,End=$next_month" \
  --metric UNBLENDED_COST --granularity MONTHLY \
  --filter "$no_credits" \
  --query 'Total.Amount' --output text 2>/dev/null); then
  printf "  \$%.2f more expected before %s\n" "$forecast" "$next_month"
else
  echo "  Not enough history for a forecast yet"
fi
