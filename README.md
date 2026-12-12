# Agentic Dev Infra

A secure, cost-efficient, reproducible, remotely accessible, and orchestrator-agnostic agentic development environment on AWS. Terraform provisions the minimal VPC and Ubuntu 24.04 x86-64 workstation; modular shell lifecycle scripts manage shared developer tooling, orchestrator adapters, and an activity-aware shutdown guard independently of infrastructure provisioning.

Gentle Shell is implemented as the initial orchestrator adapter—not a core infrastructure dependency—so it can be updated, disabled, or replaced (for example with `JarvisAIGeorge`) without recreating EC2 or reinstalling shared tooling.

| Default | Setting |
| --- | --- |
| Region | `us-east-1` |
| Workstation | Ubuntu 24.04 LTS x86-64, `t3a.large` (2 vCPUs, 8 GiB RAM, Standard CPU credits) |
| Storage | 50 GiB encrypted `gp3`, `instance_initiated_shutdown_behavior = "stop"` |
| Orchestrator | `gentle-shell` (configurable via `orchestrator` variable or `agentic-ctl orchestrator use`) |
| Shared Tooling | Git, GitHub CLI (`gh`), Rootless Docker, Tailscale, Node.js, Pi, Engram, Codex, CodeRabbit CLI, CodeRabbit Skills |
| Startup Schedule | EventBridge Scheduler enabled by default: `09:00` `America/Guayaquil`, Mon–Sun |
| Graceful Shutdown | Systemd activity-aware guard (`00:00`, 5m retry, 10m consecutive idle); **disabled by default** (`graceful_shutdown_enabled = false`) because Gentle Shell lacks verified full RPC/subagent status and task admission control |
| Alerts | CloudWatch health, CPU, and scheduler-dropped alarms + $35 monthly AWS Budget |

## Documentation

- [Architecture, security, and known limitations](docs/architecture.md)
- [Deployment, authentication, tooling lifecycle, and operations](docs/deployment.md)
- [Orchestrator contract, adapter guide, and replacing Gentle Shell](docs/orchestrators.md)
- [Estimated AWS costs and workload sizing](docs/costs.md)

## Validation and Testing

This project distinguishes three verification tiers:

1. **Static validation** (local or CI, no AWS credentials):
   ```sh
   terraform fmt -check -recursive
   terraform init -backend=false -input=false -lockfile=readonly
   terraform validate
   terraform test
   ```
2. **Automated unit and behavioral tests** (local Linux/WSL/Git Bash or CI, mocked external binaries/adapters):
   ```sh
   bash tests/scripts/run-tests.sh
   ```
3. **Runtime EC2 integration tests** (requires a deployed EC2 instance—never claimed verified by static/unit checks alone): see the runtime verification checklist in [docs/deployment.md](docs/deployment.md#runtime-ec2-verification-checklist).

GitHub Actions (`.github/workflows/terraform.yml`) runs Terraform format/validate/tests, Bash syntax checks, `shellcheck`, and `tests/scripts/run-tests.sh` on every push and pull request.
