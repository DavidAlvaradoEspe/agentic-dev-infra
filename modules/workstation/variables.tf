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
