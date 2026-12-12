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

variable "schedule" {
  description = "Optional weekday start/stop schedule. Expressions and IANA time zone are editable."
  type = object({
    enabled  = optional(bool, false)
    timezone = optional(string, "America/Guayaquil")
    start    = optional(string, "cron(0 8 ? * MON-FRI *)")
    stop     = optional(string, "cron(0 18 ? * MON-FRI *)")
  })
  default = {}

  validation {
    condition     = can(regex("^cron\\([^()]+\\)$", var.schedule.start)) && can(regex("^cron\\([^()]+\\)$", var.schedule.stop)) && var.schedule.start != var.schedule.stop
    error_message = "Use two different EventBridge cron(...) expressions."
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
