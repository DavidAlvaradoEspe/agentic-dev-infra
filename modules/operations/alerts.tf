locals {
  alarm_prefix = "arn:${data.aws_partition.current.partition}:cloudwatch:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:alarm:${var.name}"
  host_alarms = {
    status = { metric = "StatusCheckFailed", statistic = "Maximum", threshold = 1, periods = 2 }
    cpu    = { metric = "CPUUtilization", statistic = "Average", threshold = 85, periods = 3 }
  }
}

resource "aws_sns_topic" "alarms" {
  name = "${var.name}-alarms"
}

resource "aws_sns_topic_policy" "alarms" {
  arn = aws_sns_topic.alarms.arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountTopicAccess"
        Effect    = "Allow"
        Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action = [
          "SNS:GetTopicAttributes",
          "SNS:SetTopicAttributes",
          "SNS:AddPermission",
          "SNS:RemovePermission",
          "SNS:DeleteTopic",
          "SNS:Subscribe",
          "SNS:ListSubscriptionsByTopic",
          "SNS:Publish"
        ]
        Resource = aws_sns_topic.alarms.arn
      },
      {
        Sid       = "AllowCloudWatchAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.alarms.arn
        Condition = {
          StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
          ArnEquals = { "aws:SourceArn" = [
            "${local.alarm_prefix}-status",
            "${local.alarm_prefix}-cpu",
            "${local.alarm_prefix}-schedule-dropped"
          ] }
        }
      }
    ]
  })
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "workstation" {
  for_each = local.host_alarms

  alarm_name          = "${var.name}-${each.key}"
  namespace           = "AWS/EC2"
  metric_name         = each.value.metric
  statistic           = each.value.statistic
  period              = 300
  evaluation_periods  = each.value.periods
  threshold           = each.value.threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { InstanceId = var.instance_id }
  alarm_actions       = [aws_sns_topic.alarms.arn]

  depends_on = [aws_sns_topic_policy.alarms]
}

resource "aws_cloudwatch_metric_alarm" "schedule_dropped" {
  count = var.schedule_enabled ? 1 : 0

  alarm_name          = "${var.name}-schedule-dropped"
  namespace           = "AWS/Scheduler"
  metric_name         = "InvocationDroppedCount"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { ScheduleGroup = aws_scheduler_schedule_group.workstation[0].name }
  alarm_actions       = [aws_sns_topic.alarms.arn]

  depends_on = [aws_sns_topic_policy.alarms]
}

resource "aws_budgets_budget" "monthly" {
  name         = "${var.name}-${data.aws_region.current.region}-monthly"
  budget_type  = "COST"
  time_unit    = "MONTHLY"
  limit_amount = tostring(var.monthly_budget)
  limit_unit   = "USD"

  dynamic "cost_filter" {
    for_each = var.project_budget ? [var.name] : []
    content {
      name   = "TagKeyValue"
      values = [format("user:Project$%s", cost_filter.value)]
    }
  }

  dynamic "notification" {
    for_each = {
      actual_early = { kind = "ACTUAL", threshold = 80 }
      actual_limit = { kind = "ACTUAL", threshold = 100 }
      forecast     = { kind = "FORECASTED", threshold = 100 }
    }
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.kind
      subscriber_email_addresses = [var.alert_email]
    }
  }
}

output "budget_name" {
  value = aws_budgets_budget.monthly.name
}
