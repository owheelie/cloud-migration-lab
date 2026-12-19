# How the Terraform is organized

This is the guide I'd want if I joined the project: where each piece of infrastructure lives, how state is kept, how a change goes from a branch to AWS, and how to undo it.

## Stacks

Each folder below is its own Terraform root with its own state file. A plan in one stack can't touch resources in another, so a mistake stays small.

| Stack | What it owns | State key |
|---|---|---|
| `bootstrap/` | The S3 bucket that holds every state file | `bootstrap/terraform.tfstate` |
| `infra/account/` | Monthly budget and cost anomaly alerts | `account/terraform.tfstate` |
| `infra/content-api/` | Content bucket, content Lambda, HTTP API, access logs | `content-api/terraform.tfstate` |
| `infra/ingest/` | Landing bucket, queue and dead-letter queue, worker Lambda, alarm | `ingest/terraform.tfstate` |

Apply order matters once, on a new account: `bootstrap/` first, then `infra/content-api/` before `infra/ingest/`, because the worker looks up the content bucket by name. After that each stack is changed on its own.

## State

- One S3 bucket holds all four state files. It is versioned, encrypted, private and HTTPS-only, and old versions are kept for 90 days, so a bad write can be rolled back.
- Locking uses S3's native lock file (`use_lockfile = true`). No DynamoDB table.
- The bucket name contains the account ID, so it lives in a git-ignored `backend.hcl`. Each stack has a committed `backend.hcl.example` to copy.
- Every stack commits its `.terraform.lock.hcl`, so CI and my machine install exactly the same provider builds.

## Credentials

No stack names a profile or holds keys. Terraform takes credentials from the environment: `AWS_PROFILE` with short-lived role credentials on my machine, and OIDC in CI. Every provider also sets `allowed_account_ids` from `TF_VAR_aws_account_id`, so a shell signed in to the wrong account stops with an error instead of planning against it.

## Names and tags

- Everything starts with `cml-`. Bucket names end with the account ID and region, which come from data sources rather than the code.
- Each provider sets `default_tags`: `Project`, `ManagedBy` and `Component` (the stack name). `scripts/aws-tag-coverage.sh` proves every resource has them.

## Making a change

1. Open an issue, then a branch named for the change, like `infra/api-access-logs`.
2. Edit, then run `terraform fmt` and `terraform validate` in the stack.
3. Run `terraform plan` and read it. Anything I didn't mean to change stops the work.
4. Open a pull request. CI runs format and validate on every stack, the unit tests, a secret scan, a workflow scan and CodeQL. `main` won't accept the merge until all of them pass.
5. After the merge, plan again from `main` and apply that plan, so `main` always matches what is live.
6. Confirm nothing is left over: `terraform plan -detailed-exitcode` returns 0 when AWS matches the code.

If an unrelated change shows up in the plan (a rebuilt Lambda bundle, for example), apply the intended change on its own with `-target`, then deal with the other change in its own step.

## Rolling back

| What went wrong | How to undo it |
|---|---|
| A merged change | Revert the pull request, then plan and apply from `main` |
| A Lambda release | Revert the code change, rebuild, apply, then check that `/api/content/about` still returns 200 |
| Content | Replaced versions stay in the content bucket for 30 days |
| A bad state write (last resort) | Restore the previous state version, below |

Restoring state, from inside the stack's folder:

    terraform state pull > before-restore.tfstate
    aws s3api list-object-versions --bucket <state-bucket> --prefix content-api/terraform.tfstate \
      --query 'Versions[].[VersionId,LastModified]' --output table
    aws s3api get-object --bucket <state-bucket> --key content-api/terraform.tfstate \
      --version-id <version> restored.tfstate
    terraform state push -force restored.tfstate
    terraform plan

Keep `before-restore.tfstate` until the plan looks right, and delete both files afterwards. State can hold sensitive values.

## Environments

There is one environment. The AWS account is a single-region project account, and copying every stack into dev, staging and prod would triple the cost with nobody using the extra copies.

The layout is ready for more. A second environment would get its own state keys through its own `backend.hcl`, its own values through a `.tfvars` file, and ideally its own AWS account, so a dev mistake can't reach prod.

## Not automated yet

- `terraform apply` runs from my machine with short-lived role credentials. Running the plan in CI, with a read-only role that GitHub signs into through OIDC, is next.
- Checkov runs by hand. It goes into CI next, with every skipped check written down with its reason.
