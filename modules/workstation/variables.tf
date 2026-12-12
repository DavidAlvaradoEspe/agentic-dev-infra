variable "name" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "security_group_id" {
  type = string
}

variable "instance_type" {
  type = string
}

variable "ubuntu_ami_id" {
  type = string
}

variable "root_volume_gib" {
  type = number
}

variable "credit_mode" {
  type = string
}

variable "orchestrator" {
  type = string
}

variable "enable_coderabbit_cli" {
  type = bool
}

variable "enable_coderabbit_skills" {
  type = bool
}

variable "enable_gentle_shell_server" {
  type = bool
}

variable "schedule_enabled" {
  type = bool
}

variable "start_time" {
  type = string
}

variable "stop_time" {
  type = string
}

variable "schedule_timezone" {
  type = string
}

variable "schedule_days" {
  type = list(string)
}

variable "graceful_shutdown_enabled" {
  type = bool
}

variable "shutdown_retry_minutes" {
  type = number
}

variable "shutdown_idle_minutes" {
  type = number
}
