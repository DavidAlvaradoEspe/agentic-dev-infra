module "network" {
  source      = "./modules/network"
  name        = var.name
  vpc_cidr    = var.vpc_cidr
  subnet_cidr = var.subnet_cidr
}

module "workstation" {
  source            = "./modules/workstation"
  name              = var.name
  subnet_id         = module.network.subnet_id
  security_group_id = module.network.security_group_id
  instance_type     = var.instance_type
  ubuntu_ami_id     = var.ubuntu_ami_id
  root_volume_gib   = var.root_volume_gib
  credit_mode       = var.credit_mode
}

module "operations" {
  source = "./modules/operations"

  name           = var.name
  instance_id    = module.workstation.instance_id
  instance_arn   = module.workstation.instance_arn
  schedule       = var.schedule
  alert_email    = var.alert_email
  monthly_budget = var.monthly_budget
  project_budget = var.project_budget
}
