# cloud-migration-lab

I'm moving a small website backend off a single "on-prem" server and onto AWS, one route at a time. Everything is defined in Terraform.

The approach is the one I'd use on a real migration: keep the old server in front, move routes behind it one at a time, and make every step easy to undo. Users keep the same URLs the whole way through, and DNS only changes at the very end.

## Where it stands

| Part | Status |
|---|---|
| Terraform state backend | Done |
| Content API | Done, running |
| Ingest pipeline | Done, running, failure-tested |
| Legacy host and route-by-route cutover | Next |
| Jenkins pipeline | Planned |
| Document tagging with Bedrock | Planned |
| DNS cutover plan | Planned |

## Architecture

![Architecture diagram](docs/architecture.png)

This is where the project is heading. The legacy host, Jenkins and Bedrock aren't built yet; the table above shows what is. The diagram is generated from [`docs/architecture.py`](docs/architecture.py) with the [diagrams](https://diagrams.mingrammer.com) library, so it changes in the same pull request as the code.

## Content API

`GET /api/content/{slug}` returns the page stored at `content/{slug}.json` in the content bucket.

~~~bash
curl https://<api-id>.execute-api.us-east-2.amazonaws.com/api/content/about
~~~

| Status | When |
|---|---|
| 200 | Page found (cached for 60 seconds) |
| 400 | The slug isn't lowercase words separated by hyphens |
| 404 | No page with that slug |
| 500 | Storage error. Details go to the logs, never to the caller. |

## Ingest pipeline

Drop a file into `incoming/` in the landing bucket. S3 sends an event to SQS, and a worker Lambda decides where it goes:

| Upload | Ends up in |
|---|---|
| `.json` with a valid `slug` and `title` | `content/<slug>.json`, served right away by the content API |
| `.png` `.jpg` `.jpeg` `.webp` `.gif` | `assets/images/` |
| `.pdf` | `assets/documents/` |
| Anything else, unsafe names, files over 10 MB | Rejected and logged, not retried |

~~~bash
aws s3 cp page.json s3://<landing-bucket>/incoming/page.json
~~~

Bad input gets rejected, because retrying won't fix it. Real failures get three retries, then the message moves to a dead-letter queue and an alarm emails me. The worker reports failures per message, so one bad file doesn't send the whole batch back to the queue.

I didn't want to just assume that worked, so I broke the worker on purpose: I pointed it at a bucket that doesn't exist and uploaded a valid page. It failed three times, landed in the dead-letter queue, and the alarm fired three minutes later. `terraform plan` caught the manual change, I put it back, replayed the message, and the page published. Nothing was lost. The steps and timeline are in the [DLQ runbook](docs/runbooks/ingest-dlq.md).

## Security

- No root user and no long-lived AWS keys. I sign in with short-lived role credentials.
- Each Lambda has its own IAM role with only the permissions it actually uses.
- Buckets are private, encrypted and HTTPS-only.
- Account-specific values never go into the repo.
- Secrets get checked three times: a gitleaks pre-commit hook, GitHub push protection, and a gitleaks scan of the full history in CI.
- `main` only takes pull requests, and every one has to pass CI.
- CI actions are pinned to exact commits. Dependabot keeps them and the npm packages current, without bumping anything that has to match the Lambda runtime.

## Cost

It costs close to nothing while idle. The Lambdas are small and run on arm64, logs are kept for seven days, there's no NAT gateway or load balancer, and any EC2 instance gets destroyed at the end of the session that needed it. A budget alert emails me if spending heads past $10 a month. It counts usage before credits, so a quiet drain on the credits still shows up.

## Running it yourself

Each service tests and builds on its own. The build also loads the bundle, so a Lambda that would crash on startup fails here first.

~~~bash
cd services/content-api        # or services/ingest-worker
npm ci
npm test
npm run build
~~~

Infrastructure is split into stacks with separate state. Apply `bootstrap/` once per account, then the others:

~~~bash
export AWS_PROFILE=eml                  # your AWS CLI profile
export TF_VAR_aws_account_id=$(aws sts get-caller-identity --query Account --output text)
cd infra/content-api
cp backend.hcl.example backend.hcl   # add your state bucket
terraform init -backend-config=backend.hcl
terraform plan
~~~

Each stack only runs against the account in `TF_VAR_aws_account_id`, so a shell pointed at the wrong account fails before anything is planned.

After cloning, run `pre-commit install` once to turn on the secret check.

## Repository layout

| Path | Contents |
|---|---|
| `bootstrap/` | S3 bucket for Terraform state, applied once per account |
| `infra/content-api/` | Content API: private bucket, IAM role, Lambda, HTTP API |
| `infra/ingest/` | Ingest pipeline: landing bucket, SQS queue and dead-letter queue, worker Lambda, alarm |
| `infra/account/` | Account-wide guardrails: monthly budget and cost anomaly alerts |
| `services/content-api/` | TypeScript handler, tests and build script |
| `services/ingest-worker/` | TypeScript worker, tests and build script |
| `scripts/` | Read-only checks: costs, unexpected services, tag coverage |
| `docs/` | Architecture diagram and the code that draws it, [how the Terraform is organized](docs/terraform.md), [costs](docs/costs.md) |
| `docs/runbooks/` | What to do when something breaks |
| `.github/` | CI and Dependabot settings |

## Why I built this

Most of my infrastructure work isn't public, so this repo is where I can show how I approach a migration: small steps you can undo, everything in code, and proof that the safety nets actually work instead of a diagram that says they do.

## Terms used here

| Term | What it means |
|---|---|
| Cutover | The moment traffic moves from the old system to the new one. |
| DNS | The internet's address book. It points a domain name at the server that answers it. Changing it is usually the last step of a migration. |
| CI (continuous integration) | Checks that run automatically on every change: tests, builds and a secret scan. A change can't be merged unless they all pass. |
| Pull request | A proposed change that gets tested, and reviewed if needed, before it joins the main branch. |
| Terraform | A tool for describing cloud infrastructure as code, so it can be reviewed, versioned and rebuilt the same way every time. |
| Terraform state | Terraform's record of what it has built. It lives in S3 so it can't be lost, and it's locked so two runs can't change it at once. |
| Drift | When the real infrastructure no longer matches the code, usually because someone changed it by hand. `terraform plan` shows it. |
| AWS Lambda | Code that runs on demand without managing a server. You pay per request. |
| S3 | AWS file storage. |
| SQS | A message queue. It holds work until the worker is ready, so nothing gets lost if the worker is down. |
| Dead-letter queue (DLQ) | Where a message goes after failing several times, so it can be looked at and replayed instead of being lost. |
| API Gateway | The public front door for the content API. |
| IAM role | A set of permissions. Each Lambda gets its own, limited to what it needs. |
| Runbook | Step-by-step instructions for handling a specific problem. |
