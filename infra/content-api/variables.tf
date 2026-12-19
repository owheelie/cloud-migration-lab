variable "aws_account_id" {
  description = "The only AWS account this stack may run against. Set with TF_VAR_aws_account_id so it stays out of git."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be a 12-digit AWS account ID."
  }
}
