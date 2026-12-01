variable "alert_email" {
  description = "Where budget alerts go. Set with TF_VAR_alert_email so it stays out of git."
  type        = string
  sensitive   = true
}
