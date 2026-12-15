mock_provider "aws" {
  mock_data "aws_ami" {
    defaults = {
      id = "ami-0123456789abcdef0"
    }
  }

  mock_data "aws_ec2_instance_type" {
    defaults = {
      burstable_performance_supported = true
      supported_architectures         = ["x86_64"]
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }
}

variables {
  ubuntu_ami_id = "ami-0123456789abcdef0"
  alert_email   = "dev@example.com"
}

run "root_defaults_and_outputs" {
  command = plan

  assert {
    condition     = var.schedule_enabled == true
    error_message = "Startup scheduling must be enabled by default."
  }

  assert {
    condition     = var.start_time == "09:00" && var.stop_time == "00:00" && var.schedule_timezone == "America/Guayaquil"
    error_message = "Default schedule window must be 09:00-00:00 America/Guayaquil."
  }

  assert {
    condition     = var.graceful_shutdown_enabled == false
    error_message = "Automatic graceful shutdown must default to false until adapter safety validation passes."
  }

  assert {
    condition     = var.shutdown_retry_minutes == 5 && var.shutdown_idle_minutes == 10
    error_message = "Default shutdown retry/idle thresholds must be 5 and 10 minutes."
  }

  assert {
    condition     = output.orchestrator == "gentle-shell"
    error_message = "Default orchestrator must be gentle-shell."
  }

  assert {
    condition     = output.start_schedule_expression == "cron(0 9 ? * * *)"
    error_message = "All-days 09:00 start schedule must render cron(0 9 ? * * *)."
  }
}

run "weekday_subset_schedule_expression" {
  command = plan

  variables {
    start_time    = "08:30"
    stop_time     = "22:00"
    schedule_days = ["MON", "TUE", "WED", "THU", "FRI"]
  }

  assert {
    condition     = output.start_schedule_expression == "cron(30 8 ? * MON,TUE,WED,THU,FRI *)"
    error_message = "Weekday subset must render comma-separated EventBridge days."
  }
}

run "schedule_disabled_creates_no_expression" {
  command = plan

  variables {
    schedule_enabled = false
  }

  assert {
    condition     = output.start_schedule_expression == null
    error_message = "start_schedule_expression output must be null when schedule_enabled is false."
  }
}

run "operations_module_start_only_iam_policy" {
  command = plan

  module {
    source = "./modules/operations"
  }

  variables {
    name              = "agentic-dev-infra"
    instance_id       = "i-0123456789abcdef0"
    instance_arn      = "arn:aws:ec2:us-east-1:123456789012:instance/i-0123456789abcdef0"
    schedule_enabled  = true
    start_time        = "09:00"
    stop_time         = "00:00"
    schedule_timezone = "America/Guayaquil"
    schedule_days     = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
    alert_email       = "dev@example.com"
    monthly_budget    = 35
    project_budget    = false
  }

  assert {
    condition     = length(aws_scheduler_schedule.start) == 1
    error_message = "EventBridge Scheduler must create the startup schedule when schedule_enabled is true."
  }

  assert {
    condition     = !strcontains(aws_iam_role_policy.scheduler[0].policy, "ec2:StopInstances")
    error_message = "EventBridge Scheduler IAM policy must not grant ec2:StopInstances."
  }

  assert {
    condition     = strcontains(aws_iam_role_policy.scheduler[0].policy, "ec2:StartInstances")
    error_message = "EventBridge Scheduler IAM policy must grant ec2:StartInstances."
  }
}

run "workstation_module_stop_behavior_and_userdata_budget" {
  command = plan

  module {
    source = "./modules/workstation"
  }

  variables {
    name                       = "agentic-dev-infra"
    subnet_id                  = "subnet-0123456789abcdef0"
    security_group_id          = "sg-0123456789abcdef0"
    instance_type              = "t3a.large"
    ubuntu_ami_id              = "ami-0123456789abcdef0"
    root_volume_gib            = 50
    credit_mode                = "standard"
    orchestrator               = "gentle-shell"
    enable_coderabbit_cli      = true
    enable_coderabbit_skills   = true
    enable_gentle_shell_server = false
    schedule_enabled           = true
    start_time                 = "09:00"
    stop_time                  = "00:00"
    schedule_timezone          = "America/Guayaquil"
    schedule_days              = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
    graceful_shutdown_enabled  = false
    shutdown_retry_minutes     = 5
    shutdown_idle_minutes      = 10
  }

  assert {
    condition     = aws_instance.this.instance_initiated_shutdown_behavior == "stop"
    error_message = "EC2 instance_initiated_shutdown_behavior must be explicitly set to stop."
  }

  assert {
    condition     = aws_instance.this.root_block_device[0].encrypted == true
    error_message = "EC2 root volume must be encrypted."
  }

  assert {
    condition     = length(aws_ssm_parameter.scripts) > 0 && alltrue([for p in values(aws_ssm_parameter.scripts) : p.tier == "Standard" && length(p.value) <= 4096])
    error_message = "Bootstrap script chunks must use free Standard SSM parameters <= 4096 bytes each."
  }

  assert {
    condition = alltrue([
      for stmt in jsondecode(aws_iam_role_policy.ssm.policy).Statement : (
        alltrue([
          for r in flatten([stmt.Resource]) :
          r == "arn:aws:ssm:us-east-1:123456789012:parameter/agentic-dev-infra/bootstrap" ||
          r == "arn:aws:ssm:us-east-1:123456789012:parameter/agentic-dev-infra/bootstrap/*"
        ])
      )
      if stmt.Effect == "Allow" && contains(flatten([stmt.Action]), "ssm:GetParametersByPath")
      ]) && anytrue([
      for stmt in jsondecode(aws_iam_role_policy.ssm.policy).Statement :
      stmt.Effect == "Allow" && contains(flatten([stmt.Action]), "ssm:GetParametersByPath")
    ])
    error_message = "SSM bootstrap read permission must be scoped strictly to this stack's bootstrap parameter path (never '*')."
  }
}

run "reject_invalid_start_time" {
  command = plan

  variables {
    start_time = "25:00"
  }

  expect_failures = [var.start_time]
}

run "reject_duplicate_schedule_days" {
  command = plan

  variables {
    schedule_days = ["MON", "MON"]
  }

  expect_failures = [var.schedule_days]
}

run "reject_equal_start_and_stop_time" {
  command = plan

  variables {
    start_time = "09:00"
    stop_time  = "09:00"
  }

  expect_failures = [var.stop_time]
}

run "reject_invalid_retry_minutes" {
  command = plan

  variables {
    shutdown_retry_minutes = 0
  }

  expect_failures = [var.shutdown_retry_minutes]
}
