# Costs

This lab is built to cost close to nothing. The numbers below come from Cost Explorer with credits left out, so they show what the account would pay without the Free plan.

## What it costs

From 1 to 10 December 2026 the whole account cost $0.000062.

| Usage type | What causes it | Cost |
|---|---|---|
| Requests-Tier1 | S3 writes and lists (deploys, the ingest pipeline) | $0.000050 |
| AWSSecretsManagerAPIRequest | One ListSecrets call by Resource Explorer | $0.000005 |
| Requests-Tier2 | S3 reads | $0.000005 |
| TimedStorage-ByteHrs | Data stored in the three buckets | $0.000002 |

Lambda, API Gateway, SQS, SNS and CloudWatch stay inside their free tiers at this traffic, so they cost nothing.

## Guardrails

- A $10 monthly budget (`infra/account/budget.tf`) emails at 50% of actual spend and at 100% of forecast. Credits are not counted.
- Cost Anomaly Detection (`infra/account/anomaly.tf`) sends a daily email when an anomaly reaches $1 of impact.
- The API is throttled to 10 requests a second, with bursts of 20.
- The ingest worker runs at most 2 copies at once.
- Lifecycle rules expire replaced content after 30 days, landing uploads after 7 and old state versions after 90.
- Logs are kept for 7 days.
- CI jobs stop after 10 minutes (CodeQL after 15), so a hung job cannot run for hours.

## Checking it

    export AWS_PROFILE=eml
    scripts/aws-costs.sh                # month to date by service and usage type, about 3 cents a run
    scripts/aws-unexpected-services.sh  # services on the bill this project does not deploy, about 1 cent
    scripts/aws-tag-coverage.sh         # every resource tagged or explained, free

Cost Explorer data runs about a day behind. The last two scripts exit with 1 when something needs a look, so they can run as checks.

## What I chose not to pay for

| Option | Rough cost | Why not here |
|---|---|---|
| Customer-managed KMS keys | about $1 a month each | AWS-managed keys already encrypt everything |
| Lambdas inside a VPC | about $32 a month for a NAT gateway | The functions only call S3 and SQS through IAM |
| Cross-region replication | doubles storage | The account is limited to us-east-2 |
| Long log retention | small, but grows every month | Lab logs are kept short on purpose |

In production I would revisit each of these.

## Limits of this account

This is a project account linked to a parent account, so cost allocation tags cannot be turned on here and costs cannot be split by the `Component` tag. At this size each usage type maps to one or two resources, so the report above tells the same story.
