variable "name" {
  type = string
}

variable "instance_id" {
  type = string
}

variable "instance_arn" {
  type = string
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

variable "alert_email" {
  type = string
}

variable "monthly_budget" {
  type = number
}

variable "project_budget" {
  type = bool
}
