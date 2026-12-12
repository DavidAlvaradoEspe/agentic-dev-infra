variable "aws_region" {
  description = "AWS commercial region for the stack."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Unique stack name within the account and region. Also used for cost allocation."
  type        = string
  default     = "agentic-dev-infra"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,30}$", var.name))
    error_message = "Use 1–31 lowercase letters, digits, or hyphens, starting with a letter."
  }
}

variable "vpc_cidr" {
  description = "IPv4 CIDR for the VPC."
  type        = string
  default     = "10.42.0.0/16"
}

variable "subnet_cidr" {
  description = "IPv4 CIDR within the VPC for the workstation subnet."
  type        = string
  default     = "10.42.1.0/24"
}

variable "instance_type" {
  description = "An On-Demand x86-64 EC2 type available in the region."
  type        = string
  default     = "t3a.large"
}

variable "ubuntu_ami_id" {
  description = "Canonical Ubuntu 24.04 x86-64 AMI ID in the selected region."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^ami-[0-9a-f]{17}$", var.ubuntu_ami_id))
    error_message = "Use an EC2 AMI ID with 17 hexadecimal digits."
  }
}

variable "root_volume_gib" {
  description = "Size of the encrypted gp3 root volume."
  type        = number
  default     = 50

  validation {
    condition     = var.root_volume_gib >= 16 && var.root_volume_gib <= 16384 && floor(var.root_volume_gib) == var.root_volume_gib
    error_message = "Use a whole number between 16 and 16384 GiB."
  }
}

variable "credit_mode" {
  description = "CPU credit mode for T instances. Standard avoids surplus credit charges."
  type        = string
  default     = "standard"

  validation {
    condition     = contains(["standard", "unlimited"], var.credit_mode)
    error_message = "Use standard or unlimited."
  }
}

variable "orchestrator" {
  description = "Selected agent orchestrator adapter name installed on the workstation."
  type        = string
  default     = "gentle-shell"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,31}$", var.orchestrator))
    error_message = "Use 1–32 lowercase letters, digits, or hyphens, starting with a letter."
  }
}

variable "enable_coderabbit_cli" {
  description = "Enable OS-level CodeRabbit CLI installation and management."
  type        = bool
  default     = true
}

variable "enable_coderabbit_skills" {
  description = "Enable official CodeRabbit Skills installation and orchestrator registration."
  type        = bool
  default     = true
}

variable "enable_gentle_shell_server" {
  description = "Enable optional headless gentle-shell-server systemd user service (for GPUI desktop/mobile web access via Tailscale Serve)."
  type        = bool
  default     = false
}

variable "schedule_enabled" {
  description = "Enable automatic EC2 startup via EventBridge Scheduler. Automatic shutdown is controlled separately by graceful_shutdown_enabled and adapter safety validation."
  type        = bool
  default     = true
}

variable "start_time" {
  description = "Daily EC2 startup time in 24-hour HH:MM format in schedule_timezone."
  type        = string
  default     = "09:00"

  validation {
    condition     = can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]$", var.start_time))
    error_message = "Use 24-hour HH:MM format (00:00 through 23:59)."
  }
}

variable "stop_time" {
  description = "Daily activity-aware shutdown window start in 24-hour HH:MM format in schedule_timezone."
  type        = string
  default     = "00:00"

  validation {
    condition     = can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]$", var.stop_time))
    error_message = "Use 24-hour HH:MM format (00:00 through 23:59)."
  }

  validation {
    condition     = !(var.schedule_enabled || var.graceful_shutdown_enabled) || var.stop_time != var.start_time
    error_message = "start_time and stop_time must differ when scheduling or graceful shutdown is enabled."
  }
}

variable "schedule_timezone" {
  description = "IANA time zone for EventBridge Scheduler startup and the host shutdown timer."
  type        = string
  default     = "America/Guayaquil"

  validation {
    condition     = can(regex("^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$", var.schedule_timezone))
    error_message = "Provide a valid IANA time zone identifier such as America/Guayaquil or UTC."
  }
}

variable "schedule_days" {
  description = "Active days of the week for scheduling using uppercase 3-letter EventBridge abbreviations."
  type        = list(string)
  default     = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]

  validation {
    condition = (
      length(var.schedule_days) > 0 &&
      length(var.schedule_days) == length(distinct(var.schedule_days)) &&
      alltrue([for d in var.schedule_days : contains(["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"], d)])
    )
    error_message = "Use a non-empty list of unique days from MON, TUE, WED, THU, FRI, SAT, SUN."
  }
}

variable "graceful_shutdown_enabled" {
  description = "Allow the host systemd shutdown guard to power off EC2 when idle. Kept false by default until the active orchestrator adapter passes full activity and task admission-control safety validation."
  type        = bool
  default     = false
}

variable "shutdown_retry_minutes" {
  description = "Minutes between activity-aware shutdown guard checks during the shutdown window."
  type        = number
  default     = 5

  validation {
    condition     = var.shutdown_retry_minutes >= 1 && var.shutdown_retry_minutes <= 60 && floor(var.shutdown_retry_minutes) == var.shutdown_retry_minutes
    error_message = "Use a whole number between 1 and 60 minutes."
  }
}

variable "shutdown_idle_minutes" {
  description = "Consecutive idle minutes required before the shutdown guard initiates a stop."
  type        = number
  default     = 10

  validation {
    condition     = var.shutdown_idle_minutes >= 1 && var.shutdown_idle_minutes <= 240 && floor(var.shutdown_idle_minutes) == var.shutdown_idle_minutes
    error_message = "Use a whole number between 1 and 240 minutes."
  }
}

variable "alert_email" {
  description = "Email recipient for CloudWatch and AWS Budget alerts."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "Provide a valid alert email address."
  }
}

variable "monthly_budget" {
  description = "Monthly AWS Budget alert threshold in USD."
  type        = number
  default     = 35

  validation {
    condition     = var.monthly_budget > 0
    error_message = "Set a positive monthly limit in USD."
  }
}

variable "project_budget" {
  description = "Filter the budget by the Project cost allocation tag. Set only after activating that user-defined tag."
  type        = bool
  default     = false
}
