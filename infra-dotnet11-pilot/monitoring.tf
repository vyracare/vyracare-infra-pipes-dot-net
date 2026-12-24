locals {
  pilot_timeout_seconds = 30

  pilot_alarm_metrics = {
    errors = {
      metric_name        = "Errors"
      statistic          = "Sum"
      threshold          = 1
      evaluation_periods = 1
      description        = "One or more failed Lambda invocations within a minute."
    }
    throttles = {
      metric_name        = "Throttles"
      statistic          = "Sum"
      threshold          = 1
      evaluation_periods = 1
      description        = "One or more throttled Lambda invocations within a minute."
    }
    duration = {
      metric_name        = "Duration"
      statistic          = "Maximum"
      threshold          = local.pilot_timeout_seconds * 1000 * 0.8
      evaluation_periods = 2
      description        = "The maximum observed duration reached 80% of the Lambda timeout in two consecutive minutes."
    }
  }

  pilot_alarm_arns = [
    for name in keys(local.pilot_alarm_metrics) :
    "arn:aws:cloudwatch:${var.region}:${local.account_id}:alarm:${local.function_name}-${name}"
  ]
}

resource "aws_cloudwatch_metric_alarm" "pilot" {
  for_each = var.enable_pilot ? local.pilot_alarm_metrics : {}

  alarm_name          = "${local.function_name}-${each.key}"
  alarm_description   = each.value.description
  namespace           = "AWS/Lambda"
  metric_name         = each.value.metric_name
  statistic           = each.value.statistic
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = each.value.threshold
  period              = 60
  evaluation_periods  = each.value.evaluation_periods
  treat_missing_data  = "notBreaching"
  actions_enabled     = false

  dimensions = {
    FunctionName = aws_lambda_function.pilot[0].function_name
  }
}
