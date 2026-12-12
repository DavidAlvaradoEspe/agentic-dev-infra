# Architecture and Security

## High-Level Architecture

The stack separates four concerns so software updates, scheduling changes, and orchestrator replacements never require recreating EC2:

1. **Infrastructure provisioning (Terraform):** VPC, zero-ingress security group, Ubuntu 24.04 x86-64 EC2 instance (`stop` on OS shutdown), encrypted gp3 storage, least-privilege IAM, EventBridge startup scheduler, CloudWatch alarms, SNS, and AWS Budgets.
2. **Host & OS bootstrap (`modules/workstation/scripts/bootstrap-host.sh`):** First-boot hardening (SSM agent, masked OpenSSH, root-only IMDS firewall before `tailscaled`, linger for `developer`, shared workspace directories, and OS-level tools). Never triggers automatic software updates on subsequent boots.
3. **Independent software lifecycle (`scripts/agentic-ctl`, `scripts/versions.env`, `scripts/components/*.sh`):** Idempotent, version-pinned install, update, health, remove, and rollback scripts for shared developer tooling (`git`, `gh`, `docker`, `tailscale`, `node`, `pi`, `engram`, `codex`, `coderabbit-cli`, `coderabbit-skills`).
4. **Orchestrator adapters & activity-aware shutdown (`scripts/orchestrators/<name>/adapter.sh`, `scripts/scheduling/`):** Script-based orchestrator contract decoupled from Terraform, Tailscale, and the shutdown guard.

```mermaid
flowchart LR
    Client["Desktop or mobile"] --> Tailnet["Private Tailscale tailnet"]
    Tailnet <-->|"Tailscale SSH (always) / Serve HTTPS (optional)"| Host
    Admin["AWS operator"] --> SSM["AWS Systems Manager"]
    Host -->|"Outbound SSM"| SSM
    subgraph VPC["VPC · single subnet"]
        Host["Ubuntu 24.04 EC2 · zero SG ingress"]
        Host --- Disk[("Encrypted gp3 · stop on shutdown")]
        Guard["systemd shutdown-guard timer"] -->|"agentic.activity/v1"| Adapter["Orchestrator adapter"]
    end
    Schedule["EventBridge Scheduler"] -->|"ec2:StartInstances only"| Host
    Host -->|"EC2 metrics"| Alarms["CloudWatch alarms"]
    Schedule -->|"InvocationDroppedCount"| Alarms
    Alarms --> SNS["SNS email"]
    Budget["AWS Budgets"] --> Email["Cost alert email"]
```

## Component Responsibilities

| Layer / Component | Responsibility | Orchestrator-Dependent? |
| --- | --- | --- |
| `modules/network` | VPC, egress subnet, IGW, route table, zero-ingress SG (egress TCP 80/443, UDP 3478) | No |
| `modules/workstation` | Pinned Ubuntu 24.04 AMI, EC2 (`stop` on OS poweroff), encrypted gp3, IMDSv2, SSM-only role, compressed cloud-init | Initial config only |
| `modules/operations` | EventBridge `StartInstances`-only schedule, CloudWatch alarms, SNS email, AWS Budget | No |
| `scripts/components/*` | Independent install, update, remove, health, version pinning, checksum verification | No |
| `scripts/orchestrators/gentle-shell/adapter.sh` | Gentle Shell CLI, optional headless `gentle-shell-server`, skill registration, activity probe | Yes (swappable) |
| `scripts/scheduling/shutdown-guard.sh` | Fail-closed activity-aware shutdown state machine, CodeRabbit review detection, window/override checks | No |
| `scripts/scheduling/schedule-ctl.sh` | In-place systemd timer updates, temporary holds, dry-run, manual shutdown override | No |

## Workspace and Data Persistence Layout

Persistent data is strictly separated from replaceable software binaries and orchestrator runtimes:

| Path | Contents | Preserved Across Updates / EC2 Restarts / Orchestrator Switches |
| --- | --- | --- |
| `/home/developer/workspace/repos/` | Git repositories | Yes |
| `/home/developer/workspace/worktrees/` | Concurrent agent Git worktrees | Yes |
| `/home/developer/.engram/` | Engram persistent memory | Yes |
| `/home/developer/.codex/`, `~/.config/gh/`, `~/.coderabbit/`, `~/.gitconfig` | Authentication credentials and Git config (`0700`/`0600`) | Yes |
| `/home/developer/.config/agentic/` | User version pins, component toggles, active orchestrator override | Yes |
| `/home/developer/.local/share/agentic/` | Versioned binaries (Node, Engram, server), pinned `coderabbitai/skills`, rollback history | Yes |
| `/home/developer/.gentle-shell/`, `/home/developer/.pi/` | Gentle Shell standalone/linked configs and session history | Yes (never deleted on uninstall or switch) |
| `/usr/local/lib/agentic/`, `/usr/local/bin/agentic-*` | Replaceable lifecycle scripts and entrypoints | Replaceable in place |

> [!NOTE]
> Session history and agent memory formats are **not** assumed to be portable across different orchestrators. Repositories under `~/workspace/repos` and shared credentials remain immediately usable after switching orchestrators, while previous orchestrator state directories are retained untouched.

## Remote Access Architecture

- **Tailscale SSH (baseline, orchestrator-independent):** Works on desktop and mobile SSH clients over your private tailnet with `tmux` for persistent sessions. System OpenSSH units (`ssh.socket`, `ssh.service`) remain masked; zero public inbound ports are opened.
- **Optional headless `gentle-shell-server`:** Compatible with headless Ubuntu x86-64 without a desktop environment (X11/Wayland not required). Runs via `systemctl --user` (kept alive by `loginctl enable-linger developer`) with a systemd `PATH` drop-in (`~/.local/bin`). Desktop GPUI clients connect over Tailscale; mobile clients access the PWA via private Tailscale Serve HTTPS (`tailscale serve --bg http://127.0.0.1:47472/<secret>`). **Never** use `tailscale funnel`.
- **Alternative orchestrator note:** Orchestrators such as `JarvisAIGeorge` rely on SSH + terminal multiplexers (`Herdr`/`tmux`) and do not provide an equivalent mobile PWA server; Tailscale SSH continues working without changes.

## Security Model

### Technically Enforced Controls vs. Advisory Agent Instructions

| Control | Category | Mechanism |
| --- | --- | --- |
| Zero public SSH or app ports | **Technically enforced** | AWS Security Group has no ingress rules; OpenSSH masked; Tailscale private overlay only |
| Non-root agent execution | **Technically enforced** | `developer` has locked password, no `sudo`, no `docker` group; `umask 077` on user scripts |
| IMDS credential isolation | **Technically enforced** | IMDSv2 (`http_tokens = required`, hop limit 1) + persistent `agentic-imds.service` iptables rule blocking non-root access to `169.254.169.254` before `tailscaled` starts |
| Least-privilege IAM | **Technically enforced** | EC2 role allows SSM Session Manager channels only; EventBridge Scheduler role allows `ec2:StartInstances` on this instance ARN only with `aws:SourceAccount` and `aws:SourceArn` conditions |
| Encrypted EBS storage | **Technically enforced** | `root_block_device.encrypted = true`, `instance_initiated_shutdown_behavior = "stop"` |
| Rootless Docker | **Technically enforced** | System `docker.service`, `docker.socket`, and `containerd.service` masked; `developer` runs rootless Docker in user namespaces |
| Artifact checksum verification | **Technically enforced** | SHA-256 verification for Node, Engram (`checksums.txt`), `gentle-shell-server` (`SHA256SUMS`), and upstream `SHA256SUMS.sig` in CodeRabbit CLI installer; signed APT keyrings for Docker, Tailscale, GitHub CLI |
| Safe config parsing | **Technically enforced** | `.env` files are parsed as allowlisted `KEY=VALUE` pairs—never `source`-ed as shell code |
| Fail-closed shutdown & update guard | **Technically enforced** | Missing/stale/malformed activity, active reviews, or unsupported admission control block automatic shutdown and refuse software updates |
| Tailscale operator boundary | **Technically enforced** | `tailscale` remains root-managed (Session Manager); `tailscale set --operator=developer` is **not** enabled by default so an agent cannot modify tailnet Serve/Funnel settings |
| Human approval before PR merge | **Partially enforced / Advisory** | **Enforce technically** via GitHub branch protection rules and required PR reviews on your repositories; agent/skill prompts instructing "ask before merging" are **advisory only** |
| Bounded CodeRabbit review-fix cycles & avoiding destructive Git actions | **Advisory** | Governed by skill instructions and operator workflow; agents running as `developer` have write access to `~/workspace` and `developer`-owned credentials |

### Docker Privilege Implications

Running Docker in **rootless mode** eliminates host-root privilege escalation via the Docker socket (`/var/run/docker.sock` does not exist). However:
- Containers still share the host Linux kernel and can consume host CPU, RAM, and disk space under `developer`'s limits.
- Any volume bind-mounted from `/home/developer` exposes those files to the container. Avoid `--privileged` containers and avoid mounting `~/.codex`, `~/.config/gh`, or `~/.coderabbit` into containers.
- All agents and subagents under `developer` share one Linux UID trust boundary; use separate AWS stacks for workloads requiring strict isolation.

### External Services Receiving Development Data

Operators must account for third-party data flows when working on proprietary repositories:
- **OpenAI / ChatGPT (Codex & Pi OpenAI provider):** Receives prompts, selected code context, and tool outputs during agent sessions.
- **CodeRabbit API (`coderabbit review`):** Receives Git diffs and requested file context from the selected review scope. Never include secrets or credential files in reviewed scopes.
- **GitHub (`git`, `gh`, `coderabbitai/skills`, release downloads):** Hosts repositories, pull requests, and release artifacts.
- **Tailscale Control Plane:** Coordinates WireGuard keys, node metadata, ACLs, and MagicDNS (application payloads are end-to-end encrypted over WireGuard, or relayed encrypted via DERP).
- **AWS (EC2, SSM, CloudWatch, EventBridge, SNS, Budgets):** Hosts encrypted volumes, session channels, metrics, and alert metadata.

## Known Limitations

1. **Gentle Shell activity detection & task admission control (automatic shutdown disabled by default):**
   - `gentle-shell.agent-status/v1` tracks interactive top-level sessions under `<config home>/agent-status/`, but does not provide an authoritative registry covering all headless RPC sessions (`gentle-shell --mode rpc`), detached subagents, background queues, or remote approvals.
   - `gentle-shell-server` does not expose a documented local status API or a task admission-control (`drain`) mechanism to atomically reject newly submitted tasks during the final shutdown transition.
   - Consequently, the Gentle Shell adapter reports `activity_coverage = "partial"`, `admission_control_supported = false`, and `safe_for_auto_shutdown = false`, and both Terraform (`graceful_shutdown_enabled = false`) and `shutdown-guard.sh` keep automatic shutdown disabled until upstream support or a compliant orchestrator adapter is available.
2. **In-place Terraform script sync:** `aws_instance.this` ignores `user_data_base64` changes so script edits never destroy or recreate EC2. Deployed hosts are updated explicitly via `agentic-ctl` / `agentic-schedule` or by syncing `/usr/local/lib/agentic/`.
3. **Single-user workstation:** All concurrent agents share the `developer` Linux account; isolation between parallel coding tasks is provided via Git worktrees (`~/workspace/worktrees`), not separate OS users.
