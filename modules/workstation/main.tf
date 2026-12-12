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
  scripts_root = "${path.module}/../../scripts"
  script_files = sort([
    for rel in fileset(local.scripts_root, "**") : rel
    if !startswith(rel, "orchestrators/") || startswith(rel, "orchestrators/${var.orchestrator}/")
  ])

  schedule_env = join("\n", [
    "SCHEDULE_ENABLED=${var.schedule_enabled ? "true" : "false"}",
    "START_TIME=${var.start_time}",
    "STOP_TIME=${var.stop_time}",
    "SCHEDULE_TIMEZONE=${var.schedule_timezone}",
    "SCHEDULE_DAYS=${join(",", var.schedule_days)}",
    "GRACEFUL_SHUTDOWN_ENABLED=${var.graceful_shutdown_enabled ? "true" : "false"}",
    "SHUTDOWN_RETRY_MINUTES=${var.shutdown_retry_minutes}",
    "SHUTDOWN_IDLE_MINUTES=${var.shutdown_idle_minutes}",
    ""
  ])

  orchestrator_env = "ORCHESTRATOR=${var.orchestrator}\n"

  components_env = join("\n", [
    "ENABLE_CODERABBIT_CLI=${var.enable_coderabbit_cli ? "true" : "false"}",
    "ENABLE_CODERABBIT_SKILLS=${var.enable_coderabbit_skills ? "true" : "false"}",
    "ENABLE_GENTLE_SHELL_SERVER=${var.enable_gentle_shell_server ? "true" : "false"}",
    ""
  ])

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
    write_files = concat(
      [
        {
          path        = "/usr/local/bin/agentic-bootstrap-host"
          owner       = "root:root"
          permissions = "0755"
          content     = file("${path.module}/scripts/bootstrap-host.sh")
        },
        {
          path        = "/usr/local/bin/agentic-install-tools"
          owner       = "root:root"
          permissions = "0755"
          content     = file("${path.module}/scripts/install-tools.sh")
        },
        {
          path        = "/etc/agentic/schedule.env"
          owner       = "root:root"
          permissions = "0644"
          content     = local.schedule_env
        },
        {
          path        = "/etc/agentic/orchestrator.env"
          owner       = "root:root"
          permissions = "0644"
          content     = local.orchestrator_env
        },
        {
          path        = "/etc/agentic/components.env"
          owner       = "root:root"
          permissions = "0644"
          content     = local.components_env
        }
      ],
      [
        for rel in local.script_files : {
          path        = "/usr/local/lib/agentic/${rel}"
          owner       = "root:root"
          permissions = endswith(rel, ".env") ? "0644" : "0755"
          content     = file("${local.scripts_root}/${rel}")
        }
      ]
    )
    runcmd = [["/usr/local/bin/agentic-bootstrap-host", data.aws_region.current.region]]
  }

  # Cloud-init natively decompresses gzipped user_data_base64 on Ubuntu.
  user_data_base64    = base64gzip("#cloud-config\n${yamlencode(local.cloud_config)}")
  user_data_raw_bytes = floor(length(replace(local.user_data_base64, "=", "")) * 3 / 4)
}

resource "aws_instance" "this" {
  ami                                  = data.aws_ami.ubuntu.id
  instance_type                        = var.instance_type
  subnet_id                            = var.subnet_id
  vpc_security_group_ids               = [var.security_group_id]
  associate_public_ip_address          = true
  iam_instance_profile                 = aws_iam_instance_profile.ssm.name
  instance_initiated_shutdown_behavior = "stop"
  user_data_base64                     = local.user_data_base64
  monitoring                           = false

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
    ignore_changes = [user_data_base64]

    precondition {
      condition     = contains(data.aws_ec2_instance_type.workstation.supported_architectures, "x86_64")
      error_message = "The workstation requires an x86-64 EC2 instance type."
    }

    precondition {
      condition     = local.user_data_raw_bytes <= 16384
      error_message = "Compressed EC2 user_data exceeds AWS's 16384-byte limit."
    }

    precondition {
      condition     = !(var.schedule_enabled || var.graceful_shutdown_enabled) || var.start_time != var.stop_time
      error_message = "start_time and stop_time must differ when scheduling or graceful shutdown is enabled."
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
