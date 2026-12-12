variable "name" {
  type = string
}

variable "instance_id" {
  type = string
}

variable "instance_arn" {
  type = string
}

variable "schedule" {
  type = object({
    enabled  = bool
    timezone = string
    start    = string
    stop     = string
  })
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
