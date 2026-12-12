output "instance_id" {
  description = "Workstation EC2 instance ID."
  value       = module.workstation.instance_id
}

output "ubuntu_ami_id" {
  description = "Pinned Canonical Ubuntu image used by the instance."
  value       = module.workstation.ami_id
}

output "ssm_command" {
  description = "Start an administrative session from a machine with AWS CLI and the Session Manager plugin."
  value       = "aws ssm start-session --region ${var.aws_region} --target ${module.workstation.instance_id}"
}

output "schedule_group" {
  description = "EventBridge Scheduler group, when scheduling is enabled."
  value       = module.operations.schedule_group
}

output "budget_name" {
  description = "Name in AWS Billing and Cost Management."
  value       = module.operations.budget_name
}
