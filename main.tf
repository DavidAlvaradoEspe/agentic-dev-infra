module "network" {
  source      = "./modules/network"
  name        = var.name
  vpc_cidr    = var.vpc_cidr
  subnet_cidr = var.subnet_cidr
}

module "workstation" {
  source = "./modules/workstation"

  name                       = var.name
  subnet_id                  = module.network.subnet_id
  security_group_id          = module.network.security_group_id
  instance_type              = var.instance_type
  ubuntu_ami_id              = var.ubuntu_ami_id
  root_volume_gib            = var.root_volume_gib
  credit_mode                = var.credit_mode
  orchestrator               = var.orchestrator
  enable_coderabbit_cli      = var.enable_coderabbit_cli
  enable_coderabbit_skills   = var.enable_coderabbit_skills
  enable_gentle_shell_server = var.enable_gentle_shell_server
  schedule_enabled           = var.schedule_enabled
  start_time                 = var.start_time
  stop_time                  = var.stop_time
  schedule_timezone          = var.schedule_timezone
  schedule_days              = var.schedule_days
  graceful_shutdown_enabled  = var.graceful_shutdown_enabled
  shutdown_retry_minutes     = var.shutdown_retry_minutes
  shutdown_idle_minutes      = var.shutdown_idle_minutes
}

module "operations" {
  source = "./modules/operations"

  name              = var.name
  instance_id       = module.workstation.instance_id
  instance_arn      = module.workstation.instance_arn
  schedule_enabled  = var.schedule_enabled
  start_time        = var.start_time
  stop_time         = var.stop_time
  schedule_timezone = var.schedule_timezone
  schedule_days     = var.schedule_days
  alert_email       = var.alert_email
  monthly_budget    = var.monthly_budget
  project_budget    = var.project_budget
}
