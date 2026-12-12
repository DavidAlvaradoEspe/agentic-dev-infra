data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  start_parts      = split(":", var.start_time)
  start_hour       = tonumber(local.start_parts[0])
  start_minute     = tonumber(local.start_parts[1])
  unique_days      = distinct(var.schedule_days)
  cron_days        = length(local.unique_days) == 7 ? "*" : join(",", local.unique_days)
  start_expression = "cron(${local.start_minute} ${local.start_hour} ? * ${local.cron_days} *)"
}

resource "aws_scheduler_schedule_group" "workstation" {
  count = var.schedule_enabled ? 1 : 0
  name  = var.name
}

resource "aws_iam_role" "scheduler" {
  count       = var.schedule_enabled ? 1 : 0
  name_prefix = "${var.name}-sched-"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "scheduler.amazonaws.com" }
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          "aws:SourceArn"     = aws_scheduler_schedule_group.workstation[0].arn
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "scheduler" {
  count = var.schedule_enabled ? 1 : 0
  name  = "start-workstation"
  role  = aws_iam_role.scheduler[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:StartInstances"]
      Resource = var.instance_arn
    }]
  })
}

moved {
  from = aws_scheduler_schedule.workstation["start"]
  to   = aws_scheduler_schedule.start[0]
}

resource "aws_scheduler_schedule" "start" {
  count = var.schedule_enabled ? 1 : 0

  name                         = "${var.name}-start"
  group_name                   = aws_scheduler_schedule_group.workstation[0].name
  schedule_expression          = local.start_expression
  schedule_expression_timezone = var.schedule_timezone

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = "arn:${data.aws_partition.current.partition}:scheduler:::aws-sdk:ec2:startInstances"
    role_arn = aws_iam_role.scheduler[0].arn
    input    = jsonencode({ InstanceIds = [var.instance_id] })

    retry_policy {
      maximum_event_age_in_seconds = 900
      maximum_retry_attempts       = 2
    }
  }

  lifecycle {
    precondition {
      condition     = var.start_time != var.stop_time
      error_message = "start_time and stop_time must differ when scheduling is enabled."
    }
  }

  depends_on = [aws_iam_role_policy.scheduler]
}

output "schedule_group" {
  value = one(aws_scheduler_schedule_group.workstation[*].name)
}

output "start_schedule_expression" {
  value = var.schedule_enabled ? local.start_expression : null
}
