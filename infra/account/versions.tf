terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    key          = "account/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
    # bucket and profile come from backend.hcl (not committed)
  }
}

provider "aws" {
  region = "us-east-2"

  # Credentials come from the environment: AWS_PROFILE on my machine, OIDC in CI.
  # Refuse to run against any account but this one.
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      Project   = "cloud-migration-lab"
      ManagedBy = "terraform"
      Component = "account"
    }
  }
}
