# Learns normal spend per AWS service and flags sudden jumps.
# Needs about 10 days of history before it starts alerting. Free.
resource "aws_ce_anomaly_monitor" "services" {
  name              = "cml-services"
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

# Daily email when an anomaly's total impact reaches $1.
# Email only supports DAILY or WEEKLY; IMMEDIATE would need an SNS topic.
resource "aws_ce_anomaly_subscription" "email" {
  name             = "cml-cost-anomalies"
  frequency        = "DAILY"
  monitor_arn_list = [aws_ce_anomaly_monitor.services.arn]

  subscriber {
    type    = "EMAIL"
    address = var.alert_email
  }

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = ["1"]
    }
  }
}
