data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  schedules = var.schedule.enabled ? {
    start = { expression = var.schedule.start, operation = "startInstances" }
    stop  = { expression = var.schedule.stop, operation = "stopInstances" }
  } : {}
}

resource "aws_scheduler_schedule_group" "workstation" {
  count = var.schedule.enabled ? 1 : 0
  name  = var.name
}

resource "aws_iam_role" "scheduler" {
  count       = var.schedule.enabled ? 1 : 0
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
  count = var.schedule.enabled ? 1 : 0
  name  = "start-stop-workstation"
  role  = aws_iam_role.scheduler[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:StartInstances", "ec2:StopInstances"]
      Resource = var.instance_arn
    }]
  })
}

resource "aws_scheduler_schedule" "workstation" {
  for_each = local.schedules

  name                         = "${var.name}-${each.key}"
  group_name                   = aws_scheduler_schedule_group.workstation[0].name
  schedule_expression          = each.value.expression
  schedule_expression_timezone = var.schedule.timezone

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = "arn:${data.aws_partition.current.partition}:scheduler:::aws-sdk:ec2:${each.value.operation}"
    role_arn = aws_iam_role.scheduler[0].arn
    input    = jsonencode({ InstanceIds = [var.instance_id] })

    retry_policy {
      maximum_event_age_in_seconds = 900
      maximum_retry_attempts       = 2
    }
  }

  depends_on = [aws_iam_role_policy.scheduler]
}

output "schedule_group" {
  value = one(aws_scheduler_schedule_group.workstation[*].name)
}
