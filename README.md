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

- **Orchestrator-Agnostic Lifecycle Contract & `agentic-home` Phone Launcher:** Swappable adapters for **Gentle Shell**, **Antigravity CLI (`agy`)**, **Claude Code (`claude`)**, and **Codex CLI (`codex`)** behind a unified lifecycle contract, plus `agentic-home` — a phone-friendly numbered CLI launcher with GitHub repo discovery (`gh repo list`/`clone`), `tmux` session resume, and a guided **Setup, Install & Logins** wizard (account/subscription login or silent `0600` API key entry).
- **Zero-Ingress Hardened AWS Infrastructure:** Single-subnet VPC with zero inbound Security Group rules, masked system OpenSSH, AWS Systems Manager Session Manager for root administration, Tailscale SSH (and optional private Tailscale Serve HTTPS) for daily desktop/mobile development, encrypted `gp3` storage, IMDSv2 (hop limit 1) + root-only IMDS iptables firewall, and rootless Docker.
- **Independent Version-Pinned Tooling & Rollback:** Manages Git, GitHub CLI (`gh`), Docker (rootless), Tailscale, Node.js, Pi, Engram, Codex (ChatGPT subscription device-auth), CodeRabbit CLI (OS-level), and CodeRabbit Skills (shared store + orchestrator registration) as independently installable, updatable, removable, and rollback-capable components with SHA-256 checksum / signed APT verification.
- **Fail-Closed Activity-Aware Shutdown Guard:** EventBridge Scheduler starts EC2 on schedule (`09:00 America/Guayaquil`, Mon–Sun), while a host `systemd` timer evaluates normalized orchestrator activity (`agentic.activity/v1`) and active `coderabbit`/`cr review` processes—requiring consecutive idle periods, enforcing task admission control (`drain`) against race conditions, cancelling retries at operating-window start, and failing closed whenever telemetry is missing, stale, malformed, or incomplete.
- **CodeRabbit CLI & Skills Integration:** OS-level CodeRabbit CLI accessible across all orchestrators plus pinned `coderabbitai/skills` registered into Gentle Shell's standalone (`~/.gentle-shell/agent/skills`) or linked (`~/.pi/agent/skills`) directories for bounded, agent-readable (`--agent` NDJSON) implementation–review–fix loops.
- **Cost-Conscious Defaults:** No NAT Gateways, Load Balancers, or Lambda functions; Standard CPU credits on `t3a.large` to prevent surplus credit charges; CloudWatch alarms and AWS Budgets alerts included out of the box.

## Prerequisites

- **Local machine (one-time install):**
  - [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) and the [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
  - [Terraform](https://developer.hashicorp.com/terraform/install) `>= 1.10, < 2.0` *(or Docker to run `hashicorp/terraform:1.17.3`)*
  - [Tailscale](https://tailscale.com/download) installed on your laptop (and optionally on iOS/Android)
  - *(Windows quick install via `winget`: `winget install Hashicorp.Terraform Amazon.SessionManagerPlugin Tailscale.Tailscale`)*
- **Accounts (authenticated interactively once after boot—never stored in Terraform or Git):**
  - AWS account (for Free Tier accounts, set `instance_type = "m7i-flex.large"`—2 vCPU / 8 GiB RAM—since `t3a.large` is not Free-Tier eligible)
  - [Tailscale](https://tailscale.com/) account (enable **MagicDNS** and **HTTPS Certificates** under DNS settings if you want the phone web UI)
  - Optional: GitHub (`gh`), ChatGPT subscription (`codex` / Pi), and CodeRabbit (`coderabbit`)

## End-to-End Setup (~15 Minutes, One Time)

Everything you configure in Steps 1–7 persists on encrypted EBS across daily stop/start cycles. After initial setup, you just open **Gentle Shell Desktop**, your **phone PWA**, or `ssh developer@agentic-dev` and start coding.

### 1. Deploy the AWS Infrastructure (Local Terminal)

1. Resolve the latest regional Canonical Ubuntu 24.04 x86-64 AMI ID:
   ```sh
   aws ssm get-parameter --region us-east-1 \
     --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
     --query Parameter.Value --output text
   ```
2. Copy [`terraform.tfvars.example`](terraform.tfvars.example) to `terraform.tfvars` (gitignored) and fill in:
   ```hcl
   aws_region                 = "us-east-1"
   ubuntu_ami_id              = "<ami-id-from-above>"
   alert_email                = "you@example.com"
   instance_type              = "m7i-flex.large" # Free-Tier eligible (2 vCPU, 8 GiB); or "t3a.large"
   enable_gentle_shell_server = true             # Set true if using Gentle Shell Desktop / Phone PWA
   ```
3. Initialize, plan, and apply *(on Windows PowerShell, quote `"-out=workstation.tfplan"`)*:
   ```sh
   terraform init -input=false -lockfile=readonly
   terraform validate
   terraform plan "-out=workstation.tfplan"
   terraform apply workstation.tfplan
   terraform output -raw ssm_command
   ```
4. Confirm the **AWS SNS subscription email** sent to `alert_email`.

### 2. Enroll Tailscale (AWS Session Manager as `root`)

Open Session Manager using the `ssm_command` printed above *(paste one line at a time on Windows)*:

```bash
sudo cloud-init status --wait --long
sudo agentic-ctl health host
```

All 5 host components (`git`, `gh`, `docker-host`, `tailscale`, `coderabbit-cli`) should print `OK`. Then join your tailnet:

- **Personal workstation (required for Gentle Shell Desktop "Make host" + Phone PWA):**
  ```bash
  sudo tailscale up --ssh --hostname=agentic-dev
  ```
- **Team / SSH-only workstation (tagged node — see ACL policy in [docs/deployment.md](docs/deployment.md)):**
  ```bash
  sudo tailscale up --ssh --advertise-tags=tag:agentic-dev --hostname=agentic-dev
  ```

Open the printed Tailscale login link in your browser to approve the machine. You can then exit Session Manager (`exit`).

### 3. Install Developer Tooling (Tailscale SSH as `developer`)

From your laptop (with Tailscale connected):

```sh
ssh developer@agentic-dev
```

Inside the EC2 shell:

```bash
agentic-ctl install user
grep -qxF 'export PATH="$HOME/.local/bin:$PATH"' ~/.bashrc || echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
export PATH="$HOME/.local/bin:$PATH"
agentic-ctl health all
```

All 12 components (`git`, `gh`, `docker-host`, `tailscale`, `coderabbit-cli`, `node`, `pi`, `engram`, `codex`, `docker-rootless`, `coderabbit-skills`, `orchestrator`) should report `OK`.

### 4. One-Time Tool Authentication (Guided via `agentic-home`)

Run `agentic-home` as `developer` and select **`4) Setup, install & logins`** — it shows the login status of every tool (`gh`, `coderabbit`, `codex`, `gentle-shell`, `antigravity`, `claude-code`), installs any missing CLI on demand, and lets you choose between **Account / Subscription login** (recommended, no paid API bills) or silent `chmod 0600` **API key** storage in `~/.config/agentic/secrets.env` (never in Git, Terraform, or shell history):

```bash
agentic-home
# Or check login status non-interactively:
agentic-home status
```

Set your Git author identity once:
```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

*(Tip: for **Pi / Gentle Shell** ChatGPT OAuth login, connect once with `ssh -L 1455:127.0.0.1:1455 developer@agentic-dev` so your browser callback completes automatically.)*

### 5. Optional: Gentle Shell Desktop App & Phone PWA

1. **On EC2 (as `developer`):** install and start the user daemon:
   ```bash
   export XDG_RUNTIME_DIR="/run/user/$(id -u)"
   export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
   gentle-shell-server install --tailnet --web
   gentle-shell-server status
   ```
2. **In Gentle Shell Desktop (Windows / macOS / Linux):** open **Configuration → Remote access → Machines**, add `tailscale://agentic-dev:47471`, and click **Make host**.
3. **For iPhone / Android web access:**
   - As `developer` on EC2, run `gentle-shell-server phone-url` to print your private `tailscale serve` command and phone HTTPS URL.
   - As `root` in **AWS Session Manager**, run the `sudo tailscale serve --bg ...` command it printed.
   - Open the HTTPS URL on your phone (with Tailscale connected) and tap **Share → Add to Home Screen** to use it as a PWA.

### 6. Optional: Enable Nightly Activity-Aware Auto-Stop

Automatic shutdown defaults to **off** (`graceful_shutdown_enabled = false`) because Gentle Shell does not yet expose a `drain` admission-control API. If you run `gentle-shell-server` and want EC2 to stop automatically at night (e.g., `21:00 America/Guayaquil`) once all sessions and CodeRabbit reviews have been idle for 10 consecutive minutes, opt in explicitly via Session Manager as `root`:

```bash
sudo agentic-schedule configure --stop 21:00 --graceful-shutdown true --allow-best-effort-no-drain true
sudo agentic-schedule status
sudo agentic-schedule dry-run --ignore-window
```

### Daily Workflow (After One-Time Setup)

- **From Desktop (no terminal needed):** Open **Gentle Shell Desktop**, select `agentic-dev` under Workspaces, and pick or create a session for any folder in `~/workspace/repos/`.
- **From Phone (no terminal needed):** With **Tailscale ON**, open your saved **Gentle Shell PWA** shortcut. To clone a new repo from the phone PWA, ask any session to run `gh repo clone <owner>/<repo> ~/workspace/repos/<repo>`, then tap **+ New session** pointing at `/home/developer/workspace/repos/<repo>`.
- **From Mobile SSH (Termius / Blink — recommended for lightweight phones & tablets):** With **Tailscale ON**, add host `agentic-dev` (port `22`, user `developer`, leave password/key blank — Tailscale SSH authenticates automatically). Set the host's **Startup Snippet** to `agentic-home` so every connection opens directly into the numbered menu to pick/discover a GitHub repo and launch `gentle-shell`, `codex`, `agy`, or `claude` inside `tmux`.
- **Optional `clone` & `work` terminal helpers (add once to `~/.bashrc` as `developer`):**
  ```bash
  cat <<'EOF' >> ~/.bashrc
  # >>> agentic-workspace-helpers >>>
  clone() {
    local repo="${1:?Usage: clone <repo-or-owner/repo>}" name owner
    name="${repo##*/}"; name="${name%.git}"
    if [[ "$repo" != */* ]]; then
      owner="$(gh api user -q .login 2>/dev/null)" || { echo "Pass owner/repo or run gh auth login." >&2; return 1; }
      repo="${owner}/${repo}"
    fi
    mkdir -p "$HOME/workspace/repos"
    gh repo clone "$repo" "$HOME/workspace/repos/${name}"
  }
  work() {
    local base="$HOME/workspace/repos" dir sess
    if [[ -z "${1:-}" ]]; then ls -1 "$base" 2>/dev/null || echo "No repos in $base yet."; return 0; fi
    dir="${base}/$1"
    [[ -d "$dir" ]] || { echo "Repo $1 not found in $base." >&2; ls -1 "$base" >&2; return 1; }
    sess="${1//[:.]/_}"
    if [[ -n "${TMUX:-}" ]]; then cd "$dir" && gentle-shell
    else tmux new-session -A -s "$sess" -c "$dir" "bash -ic \"gentle-shell; exec bash\""; fi
  }
  # <<< agentic-workspace-helpers <<<
  EOF
  source ~/.bashrc
  ```
  Usage from SSH / Termius:
  - `clone my-repo` (or `clone org/my-repo`) → clones into `~/workspace/repos/my-repo`
  - `work` → lists all cloned repos
  - `work my-repo` → opens or re-attaches a persistent `tmux` session in `my-repo` and starts `gentle-shell`
- **Need to stay up past stop time?** Run `sudo agentic-schedule hold 120` in Session Manager (or `sudo agentic-schedule shutdown-now` to stop early).

> See [docs/deployment.md](docs/deployment.md) for Tailscale ACL policies, Git worktree concurrency, independent updates, rollback, backup/recovery, and troubleshooting.

## How to Validate & Run Tests

This project separates **static validation**, **automated unit/behavioral tests**, and **runtime EC2 integration verification**:

### 1. Static Validation & Terraform Tests (9 tests, no AWS credentials)

```sh
terraform fmt -check -recursive
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
terraform test
```

### 2. ShellCheck & Automated Behavioral Tests (122 tests)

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

- **Fail-Closed Automatic Shutdown (Disabled by Default for Gentle Shell):** The Gentle Shell adapter inspects `gentle-shell.agent-status/v1` files, `gentle-shell-server list --json` (when enabled), and active `coderabbit`/`cr review` processes, but upstream Gentle Shell does not yet expose a task admission-control (`drain`) API. Accordingly, `graceful_shutdown_enabled` and `ALLOW_BEST_EFFORT_NO_DRAIN` both default to `false` and `shutdown-guard.sh` fails closed unless an operator explicitly opts into best-effort mode (`--allow-best-effort-no-drain true`) as `root` or switches to an adapter supporting `drain`.
- **Start-Only EventBridge Scheduler IAM:** EventBridge Scheduler only holds `ec2:StartInstances` on the single workstation ARN (`aws:SourceAccount` + `aws:SourceArn` trust-pinned). `ec2:StopInstances` is omitted so the cloud scheduler can never unconditionally kill an active agent workload.
- **No Unprivileged `tailscale --operator=developer`:** Tailscale remains root-managed from Session Manager so a compromised agent process running as `developer` cannot alter tailnet Serve/Funnel exposure.
- **Safe Key-Value Config Parsing (No `source` on User Overrides):** All `.env` configuration files are parsed with an allowlisted `KEY=VALUE` reader that never executes shell substitutions; root-executed scripts ignore unprivileged user overrides.
- **Infrastructure Decoupled from Software Lifecycle:** `aws_instance.this` keeps `user_data_base64` minimal (~1.8 KB) and delivers the full SHA-256-verified script bundle (all components, `agentic-home`, and all 4 orchestrator adapters) via free Standard-tier AWS SSM Parameter Store chunks scoped strictly to this stack, with `ignore_changes = [user_data_base64]` so upgrades, version pins, schedule changes, and orchestrator switches happen in place without recreating EC2.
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
├── .github/workflows/terraform.yml   # CI: terraform fmt/validate/test, shellcheck, 122 bash tests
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
│   ├── agentic-home                  # Phone-friendly interactive launcher, GitHub repo discovery & login wizard
│   ├── versions.env                  # Central pinned versions, SHA-256 checksums, and enable flags
│   ├── lib/common.sh                 # Safe env/secret parser, locking, checksum verification, skill sync, rollback
│   ├── components/                   # Independent scripts (git, gh, docker, tailscale, node, pi, engram, codex, coderabbit-*)
│   ├── orchestrators/                # Swappable adapters (gentle-shell, antigravity, claude-code, codex)
│   └── scheduling/                   # Activity-aware shutdown guard & host schedule/override controls
├── tests/
│   ├── validation.tftest.hcl         # Terraform 1.10+ mock-provider plan & validation tests (9 tests)
│   └── scripts/                      # Behavioral test suites (lifecycle, orchestrators, home, shutdown guard — 122 tests)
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
