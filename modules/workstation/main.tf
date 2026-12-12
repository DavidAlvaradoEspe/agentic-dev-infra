data "aws_region" "current" {}

data "aws_ami" "ubuntu" {

  owners = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "image-id"
    values = [var.ubuntu_ami_id]
  }
}

data "aws_ec2_instance_type" "workstation" {
  instance_type = var.instance_type
}

resource "aws_iam_role" "ssm" {
  name_prefix = "${var.name}-ssm-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "ssm" {
  name = "session-manager"
  role = aws_iam_role.ssm.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssm:UpdateInstanceInformation",
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel"
      ]
      Resource = "*"
    }]
  })
}

resource "aws_iam_instance_profile" "ssm" {
  name_prefix = "${var.name}-ssm-"
  role        = aws_iam_role.ssm.name
}

locals {
  scripts = {
    "agentic-bootstrap-host" = "bootstrap-host.sh"
    "agentic-install-tools"  = "install-tools.sh"
  }

  cloud_config = {
    disable_root = true
    ssh_pwauth   = false
    users = [
      "default",
      {
        name        = "developer"
        shell       = "/bin/bash"
        lock_passwd = true
        homedir     = "/home/developer"
      }
    ]
    write_files = [
      for name, filename in local.scripts : {
        path        = "/usr/local/bin/${name}"
        owner       = "root:root"
        permissions = "0755"
        content     = file("${path.module}/scripts/${filename}")
      }
    ]
    runcmd = [["/usr/local/bin/agentic-bootstrap-host", data.aws_region.current.region]]
  }
}

resource "aws_instance" "this" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [var.security_group_id]
  associate_public_ip_address = true
  iam_instance_profile        = aws_iam_instance_profile.ssm.name
  user_data                   = "#cloud-config\n${yamlencode(local.cloud_config)}"
  monitoring                  = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    http_protocol_ipv6          = "disabled"
    instance_metadata_tags      = "disabled"
  }

  root_block_device {
    encrypted             = true
    volume_type           = "gp3"
    volume_size           = var.root_volume_gib
    delete_on_termination = true
  }

  dynamic "credit_specification" {
    for_each = data.aws_ec2_instance_type.workstation.burstable_performance_supported ? [var.credit_mode] : []
    content {
      cpu_credits = credit_specification.value
    }
  }

  lifecycle {
    # Cloud-init applies these scripts only on first boot. Update deployed hosts explicitly.
    ignore_changes = [user_data]

    precondition {
      condition     = contains(data.aws_ec2_instance_type.workstation.supported_architectures, "x86_64")
      error_message = "The workstation requires an x86-64 EC2 instance type."
    }
  }

  tags        = { Name = var.name, Project = var.name }
  volume_tags = { Name = "${var.name}-root", Project = var.name, ManagedBy = "Terraform" }
  depends_on  = [aws_iam_role_policy.ssm]
}

output "instance_id" {
  value = aws_instance.this.id
}

output "instance_arn" {
  value = aws_instance.this.arn
}

output "ami_id" {
  value = data.aws_ami.ubuntu.id
}
