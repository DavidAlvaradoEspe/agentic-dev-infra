# Agentic Dev Infra

[![CI](https://github.com/DavidAlvaradoEspe/agentic-dev-infra/actions/workflows/terraform.yml/badge.svg)](https://github.com/DavidAlvaradoEspe/agentic-dev-infra/actions/workflows/terraform.yml)

A secure, cost-efficient, reproducible, remotely accessible, and **orchestrator-agnostic** agentic development workstation on **AWS**, provisioned with **Terraform** and managed by modular, idempotent shell lifecycle scripts.

**Gentle Shell** is implemented as the initial swappable orchestrator adapter—not a core infrastructure dependency—so it can be upgraded, disabled, or replaced (for example with [`JarvisAIGeorge`](https://github.com/georgewangyu/JarvisAIGeorge)) without recreating EC2, losing repositories or persistent memory, or reinstalling shared developer tooling.

## Architecture & Lifecycle

```mermaid
flowchart LR
    Client["Desktop / Mobile"] --> Tailnet["Private Tailscale Tailnet"]
    Tailnet <-->|"Tailscale SSH (Always) / Serve HTTPS (Optional)"| Host
    Admin["AWS Operator"] --> SSM["AWS Systems Manager (Session Manager)"]
    Host -->|"Outbound SSM"| SSM

    subgraph VPC["AWS VPC · Zero Public Ingress"]
        Host["Ubuntu 24.04 EC2 (Non-Root developer + Rootless Docker)"]
        Host --- Disk[("Encrypted gp3 · stop on shutdown")]
        Guard["systemd Activity-Aware Shutdown Guard"] -->|"agentic.activity/v1"| Adapter["Orchestrator Adapter (Gentle Shell)"]
    end

    Schedule["EventBridge Scheduler"] -->|"ec2:StartInstances Only"| Host
    Host -->|"EC2 Metrics"| Alarms["CloudWatch Alarms"]
    Schedule -->|"InvocationDroppedCount"| Alarms
    Alarms --> SNS["SNS Email"]
    Budget["AWS Budgets ($35/mo)"] --> Email["Cost Alert Email"]
```

## Features

- **Orchestrator-Agnostic Lifecycle Contract:** Clean script-based adapter interface (`metadata`, `install`, `update`, `uninstall`, `configure`, `start`, `stop`, `health`, `activity`, `drain`, `resume`) keeping Terraform, Tailscale, shared tooling, repositories (`~/workspace/repos`), and the shutdown guard independent of Gentle Shell.
- **Zero-Ingress Hardened AWS Infrastructure:** Single-subnet VPC with zero inbound Security Group rules, masked system OpenSSH, AWS Systems Manager Session Manager for root administration, Tailscale SSH (and optional private Tailscale Serve HTTPS) for daily desktop/mobile development, encrypted `gp3` storage, IMDSv2 (hop limit 1) + root-only IMDS iptables firewall, and rootless Docker.
- **Independent Version-Pinned Tooling & Rollback:** Manages Git, GitHub CLI (`gh`), Docker (rootless), Tailscale, Node.js, Pi, Engram, Codex (ChatGPT subscription device-auth), CodeRabbit CLI (OS-level), and CodeRabbit Skills (shared store + orchestrator registration) as independently installable, updatable, removable, and rollback-capable components with SHA-256 checksum / signed APT verification.
- **Fail-Closed Activity-Aware Shutdown Guard:** EventBridge Scheduler starts EC2 on schedule (`09:00 America/Guayaquil`, Mon–Sun), while a host `systemd` timer evaluates normalized orchestrator activity (`agentic.activity/v1`) and active `coderabbit`/`cr review` processes—requiring consecutive idle periods, enforcing task admission control (`drain`) against race conditions, cancelling retries at operating-window start, and failing closed whenever telemetry is missing, stale, malformed, or incomplete.
- **CodeRabbit CLI & Skills Integration:** OS-level CodeRabbit CLI accessible across all orchestrators plus pinned `coderabbitai/skills` registered into Gentle Shell's standalone (`~/.gentle-shell/agent/skills`) or linked (`~/.pi/agent/skills`) directories for bounded, agent-readable (`--agent` NDJSON) implementation–review–fix loops.
- **Cost-Conscious Defaults:** No NAT Gateways, Load Balancers, or Lambda functions; Standard CPU credits on `t3a.large` to prevent surplus credit charges; CloudWatch alarms and AWS Budgets alerts included out of the box.

## Prerequisites

- **Local machine:**
  - [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) and the [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
  - [Terraform](https://developer.hashicorp.com/terraform/install) `>= 1.10, < 2.0` *(or Docker to run `hashicorp/terraform:1.17.3`)*
- **Accounts (authenticated interactively after boot—never stored in Terraform or Git):**
  - AWS account with a short-lived federated session
  - [Tailscale](https://tailscale.com/) account (desktop and mobile clients)
  - Optional: ChatGPT subscription (for headless `codex login --device-auth`), GitHub account (`gh auth login`), and CodeRabbit account (`coderabbit auth login`)

## Quick Start (Deploy to AWS)

1. **Resolve the latest regional Canonical Ubuntu 24.04 x86-64 AMI ID:**
   ```sh
   aws ssm get-parameter --region us-east-1 \
     --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
     --query Parameter.Value --output text
   ```
2. **Create your local `terraform.tfvars` (gitignored):**
   Copy [`terraform.tfvars.example`](terraform.tfvars.example) to `terraform.tfvars`, set `ubuntu_ami_id` and `alert_email`, and adjust `instance_type`, `root_volume_gib`, or schedule variables if needed.
3. **Plan and apply:**
   ```sh
   terraform init -input=false -lockfile=readonly
   terraform validate
   terraform plan -out=workstation.tfplan
   terraform apply workstation.tfplan
   terraform output -raw ssm_command
   ```
4. **Enroll Tailscale (from Session Manager as `root`) and install developer tooling (as `developer`):**
   ```bash
   # In Session Manager:
   sudo cloud-init status --wait --long
   sudo tailscale up --ssh --advertise-tags=tag:agentic-dev --hostname=agentic-dev

   # Over Tailscale SSH from desktop or mobile:
   ssh developer@agentic-dev
   agentic-ctl install user
   agentic-ctl health all
   ```

> See [docs/deployment.md](docs/deployment.md) for Tailscale ACL policies, Codex ChatGPT device-auth, headless CodeRabbit OAuth port-forwarding, optional `gentle-shell-server` setup, Git worktree concurrency, independent updates, rollback, and backup/recovery procedures.

## How to Validate & Run Tests

This project separates **static validation**, **automated unit/behavioral tests**, and **runtime EC2 integration verification**:

### 1. Static Validation & Terraform Tests (9 tests, no AWS credentials)

```sh
terraform fmt -check -recursive
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
terraform test
```

### 2. ShellCheck & Automated Behavioral Tests (79 tests)

Runs on Linux/WSL/GitHub Actions Ubuntu 24.04 with mocked package managers and orchestrator adapters covering idempotency, version overrides, safe config parsing, active-workload update blocking, rollback, orchestrator switching, data preservation, and every fail-closed/race-condition path of the shutdown guard:

```sh
bash tests/scripts/run-tests.sh
```

> **Windows / Docker one-liner (no local Terraform, jq, or ShellCheck required):**
> ```powershell
> docker run --rm -e DEBIAN_FRONTEND=noninteractive -v "${PWD}:/work:ro" -w /work ubuntu:24.04 bash -c 'apt-get update -qq && apt-get install -y -qq git jq shellcheck util-linux tzdata >/dev/null && bash tests/scripts/run-tests.sh'
> ```

### 3. Runtime EC2 Integration Verification

Static and mocked tests do not substitute for live cloud verification. After applying to AWS, follow the 10-step [Runtime EC2 Verification Checklist](docs/deployment.md#9-runtime-ec2-verification-checklist).

## Tech Stack

- **Infrastructure & Cloud:** Terraform (`>= 1.10`, AWS provider `~> 6.0`), AWS EC2 (Ubuntu 24.04 LTS x86-64, encrypted `gp3`), VPC, IAM, Systems Manager (Session Manager), EventBridge Scheduler, CloudWatch Alarms, SNS, AWS Budgets
- **Security & Remote Access:** Tailscale (Tailscale SSH + optional private Tailscale Serve HTTPS), Rootless Docker, IMDSv2 + persistent root-only `iptables` guard, `systemd` services & timers
- **Developer Tooling & Orchestration:** Gentle Shell (`gentle-pi`, optional `gentle-shell-server`), Pi (`@earendil-works/pi-coding-agent`), Engram, OpenAI Codex CLI (`@openai/codex`), CodeRabbit CLI & Official CodeRabbit Skills (`coderabbitai/skills`), Node.js, Git, GitHub CLI (`gh`), `tmux`
- **Testing & CI:** GitHub Actions (SHA-pinned actions, `terraform fmt`/`validate`/`test`, `shellcheck`, Bash unit/behavioral test suite)

## Key Engineering & Security Decisions

- **Fail-Closed Automatic Shutdown (Disabled by Default for Gentle Shell):** Upstream `gentle-shell.agent-status/v1` reports interactive top-level sessions, while `gentle-shell-server` does not currently expose an authoritative local status API covering all RPC sessions, subagents, queues, and remote approvals—nor a task admission-control (`drain`) mechanism. Rather than inventing APIs or risking mid-task stops, `graceful_shutdown_enabled` defaults to `false`, the Gentle Shell adapter explicitly reports `safe_for_auto_shutdown: false`, and `shutdown-guard.sh` fails closed until verified upstream support or a compliant orchestrator adapter is active.
- **Start-Only EventBridge Scheduler IAM:** EventBridge Scheduler only holds `ec2:StartInstances` on the single workstation ARN (`aws:SourceAccount` + `aws:SourceArn` trust-pinned). `ec2:StopInstances` is omitted so the cloud scheduler can never unconditionally kill an active agent workload.
- **No Unprivileged `tailscale --operator=developer`:** Tailscale remains root-managed from Session Manager so a compromised agent process running as `developer` cannot alter tailnet Serve/Funnel exposure.
- **Safe Key-Value Config Parsing (No `source` on User Overrides):** All `.env` configuration files are parsed with an allowlisted `KEY=VALUE` reader that never executes shell substitutions; root-executed scripts ignore unprivileged user overrides.
- **Infrastructure Decoupled from Software Lifecycle:** `aws_instance.this` uses compressed `user_data_base64` (checked `<= 16,384` bytes via Terraform precondition) with `ignore_changes = [user_data_base64]`, ensuring software upgrades, version pins, schedule changes, and orchestrator switches happen cleanly in place without recreating EC2.
- **Technically Enforced Controls vs. Advisory Instructions:** Network isolation, IMDS blocking, non-root execution, rootless Docker, checksum verification, and fail-closed guards are enforced technically; PR merge approval and bounded CodeRabbit review-fix cycles are explicitly distinguished as advisory unless backed by GitHub branch protection rules.

## Estimated Monthly AWS Costs (`us-east-1`, `t3a.large`, 50 GiB `gp3`)

| Scenario | Compute + Public IPv4 | EBS `gp3` + CloudWatch | Estimated Total |
| --- | ---: | ---: | ---: |
| Weekdays 10 h/day (220 h/mo) | $17.64 | $4.30 | **$21.94 / mo** |
| Daily 09:00–00:00 (456 h/mo) | $36.57 | $4.30 | **$40.87 / mo** |
| Always On (730 h/mo) | $58.55 | $4.20 | **$62.75 / mo** |

> EBS storage and CloudWatch alarms continue billing while EC2 is stopped. Because automatic shutdown defaults to `false` for safety, stop EC2 manually (`sudo agentic-schedule shutdown-now`) when idle overnight to avoid Always-On charges. See [docs/costs.md](docs/costs.md) for full breakdowns and concurrent agent sizing (`t3a.large` vs `t3a.xlarge` / `m7a.large`).

## Areas to Improve

- **Safe Auto-Shutdown for Gentle Shell:** Enable `safe_for_auto_shutdown: true` once upstream Gentle Shell exposes authoritative RPC/subagent/approval status and a `drain` task admission-control endpoint.
- **Additional Orchestrator Adapters:** Add verified adapters (such as `JarvisAIGeorge` using the contract in [docs/orchestrators.md](docs/orchestrators.md)).
- **Remote Encrypted Terraform State:** Configure a dedicated S3 backend with `use_lockfile` for team or multi-machine deployments.
- **Automated Backup Snapshots:** Add optional scheduled EBS snapshot retention (Data Lifecycle Manager) for home-directory recovery.

## Project Structure

```text
.
├── .github/workflows/terraform.yml   # CI: terraform fmt/validate/test, shellcheck, 79 bash tests
├── main.tf                           # Root module wiring (network, workstation, operations)
├── variables.tf                      # Validated infra, scheduling, orchestrator, and tool variables
├── outputs.tf                        # Instance ID, SSM command, orchestrator, schedule, budget outputs
├── versions.tf                       # Terraform >= 1.10 & AWS provider ~> 6.0 constraints
├── terraform.tfvars.example          # Example deployment configuration
├── modules/
│   ├── network/                      # VPC, egress subnet, IGW, zero-ingress Security Group
│   ├── operations/                   # Start-only EventBridge Scheduler, CloudWatch alarms, SNS, Budget
│   └── workstation/                  # EC2 (stop behavior), encrypted gp3, SSM role, cloud-init bootstrap
├── scripts/
│   ├── agentic-ctl                   # Unified lifecycle CLI (install, update, remove, rollback, health)
│   ├── versions.env                  # Central pinned versions, SHA-256 checksums, and enable flags
│   ├── lib/common.sh                 # Safe env parser, locking, checksum verification, rollback history
│   ├── components/                   # Independent scripts (git, gh, docker, tailscale, node, pi, engram, codex, coderabbit-*)
│   ├── orchestrators/gentle-shell/   # Initial orchestrator adapter implementing the lifecycle contract
│   └── scheduling/                   # Activity-aware shutdown guard & host schedule/override controls
├── tests/
│   ├── validation.tftest.hcl         # Terraform 1.10+ mock-provider plan & validation tests (9 tests)
│   └── scripts/                      # Behavioral test suites (lifecycle, orchestrator, shutdown guard — 79 tests)
└── docs/
    ├── architecture.md               # Layered architecture, security boundaries, data layout, limitations
    ├── deployment.md                 # Deployment, auth flows, remote access, updates, rollback, troubleshooting
    ├── orchestrators.md              # Adapter contract, authoring guide, replacing Gentle Shell with JarvisAIGeorge
    └── costs.md                      # Monthly cost estimates, stopped-state billing, concurrency sizing
```

## Documentation

- [Architecture, security model, and known limitations](docs/architecture.md)
- [Deployment, authentication, tooling lifecycle, and operations](docs/deployment.md)
- [Orchestrator contract, adapter guide, and replacing Gentle Shell](docs/orchestrators.md)
- [Estimated AWS costs and concurrent workload sizing](docs/costs.md)
