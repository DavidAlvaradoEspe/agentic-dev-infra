# Deployment, Lifecycle, and Operations

Run Terraform and AWS CLI commands locally. Run host commands inside an AWS Systems Manager (SSM) session (for `root` administration) or a Tailscale SSH session (as `developer`).

## 1. Infrastructure Deployment

1. Copy [terraform.tfvars.example](../terraform.tfvars.example) to `terraform.tfvars` and set `alert_email` and a regional Canonical Ubuntu 24.04 x86-64 `ubuntu_ami_id`:
   ```sh
   aws ssm get-parameter --region us-east-1 \
     --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
     --query Parameter.Value --output text
   ```
2. Validate, plan, and apply (do not store credentials in `terraform.tfvars`, state, or cloud-init):
   ```sh
   terraform init -input=false -lockfile=readonly
   terraform validate
   terraform plan -out=workstation.tfplan
   terraform show workstation.tfplan
   terraform apply workstation.tfplan
   terraform output -raw ssm_command
   ```
3. Confirm the SNS subscription email, then connect via Session Manager and verify first-boot completion:
   ```bash
   sudo cloud-init status --wait --long
   test -f /var/lib/agentic-dev-infra/host-ready
   sudo systemctl is-active tailscaled agentic-imds
   sudo agentic-ctl health host
   ```

## 2. Authentication Procedures

Never place tokens, API keys, or Tailscale auth keys in repository files, Terraform variables, or cloud-init. Authenticate interactively after boot:

### Tailscale (from Session Manager as root)
Add the host tag and SSH rule to your tailnet policy first. Use the `tcp:22`-only grant below for SSH-only hosts; if you later enable optional private `tailscale serve` HTTPS access for `gentle-shell-server`, also include `"tcp:443"` in `grants` for the same authorized user and destination:
```json
{
  "tagOwners": { "tag:agentic-dev": ["autogroup:admin"] },
  "grants": [
    { "src": ["dev@example.com"], "dst": ["tag:agentic-dev"], "ip": ["tcp:22"] }
  ],
  "ssh": [{ "action": "check", "src": ["dev@example.com"], "dst": ["tag:agentic-dev"], "users": ["developer"] }]
}
```
*(Optional grant when using private Tailscale Serve HTTPS for `gentle-shell-server`: change `"ip": ["tcp:22"]` to `["tcp:22", "tcp:443"]`.)*
```bash
sudo tailscale up --ssh --advertise-tags=tag:agentic-dev --hostname=agentic-dev
tailscale status
```

### Install Developer Tooling (via Tailscale SSH as `developer`)
```bash
ssh developer@agentic-dev
agentic-ctl install user
# Reconnect (or export PATH="$HOME/.local/bin:$PATH") then verify:
agentic-ctl health all
```

### GitHub CLI (`gh`) and Git
```bash
gh auth login --git-protocol https --web
gh auth status
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

### Codex CLI (ChatGPT Subscription — No Paid API Key Required)
Enable device-code login in your ChatGPT security settings (or workspace admin settings), then sign in:
```bash
codex login --device-auth
codex login status
```
Inside Gentle Shell, run `/login` for Pi and choose your OpenAI Codex subscription provider.

### CodeRabbit CLI
`coderabbit auth login` completes OAuth through a localhost callback listener on the EC2 host. Because a browser on your local desktop cannot reach EC2's `127.0.0.1` callback directly over a plain SSH session, forward the localhost callback port printed by `coderabbit auth login` over Tailscale SSH (for example `ssh -L <port>:127.0.0.1:<port> developer@agentic-dev`) or open a second SSH tunnel once the CLI prints its callback URL, then complete browser sign-in. Never paste or store tokens in shell history, scripts, or environment files:
```bash
coderabbit auth login --no-browser
coderabbit auth status --agent
```
Credentials remain in CodeRabbit's user credential store under `/home/developer` and persist across EC2 restarts and binary upgrades.

## 3. Desktop and Mobile Remote Access

### Baseline (All Orchestrators): Tailscale SSH + `tmux`
Install Tailscale on desktop, iOS, or Android, join the same tailnet, and connect over SSH:
```sh
ssh developer@agentic-dev
tmux new-session -A -s work
```
Reattach from any device using the same `tmux` session.

### Optional Headless `gentle-shell-server` (GPUI Desktop & Mobile PWA)
No graphical desktop environment is needed on EC2:
1. Enable the server flag (`enable_gentle_shell_server = true` in Terraform before launch, or set `ENABLE_GENTLE_SHELL_SERVER=true` in `~/.config/agentic/components.override.env`), then install and configure as `developer`:
   ```bash
   agentic-ctl orchestrator install
   agentic-ctl orchestrator configure
   gentle-shell-server install --tailnet --tailnet-allow-identified --web
   systemctl --user daemon-reload
   systemctl --user enable --now gentle-shell-server.service
   gentle-shell-server status
   ```
2. Expose the local web UI **privately** over your tailnet (never `tailscale funnel`) from an administrative Session Manager shell (avoiding `tailscale set --operator=developer` so agent processes cannot modify tailnet exposure):
   ```bash
   # Inspect the generated web prefix path from gentle-shell-server phone-url as developer, then as root:
   sudo tailscale serve --bg http://127.0.0.1:47472/<secret-prefix>
   sudo tailscale serve status
   ```
   Enable MagicDNS and HTTPS certificates in your Tailscale admin console so mobile browsers reach the PWA over private HTTPS.

## 4. Daily Development Workflow and Concurrent Agent Sessions

Keep repositories in `~/workspace/repos` and isolate concurrent agent tasks with Git worktrees under `~/workspace/worktrees` so parallel agents never clobber each other's working tree:

```bash
cd ~/workspace/repos
git clone https://github.com/org/project.git
cd project

# Create isolated worktrees for two concurrent agent sessions:
git worktree add ~/workspace/worktrees/project-feat-a -b feat/a
git worktree add ~/workspace/worktrees/project-fix-b -b fix/b

# Run separate tmux windows/sessions per worktree:
tmux new-window -n feat-a -c ~/workspace/worktrees/project-feat-a 'gentle-shell'
tmux new-window -n fix-b  -c ~/workspace/worktrees/project-fix-b  'gentle-shell'
```

## 5. CodeRabbit CLI and Skills Workflow

- **OS-level CLI:** Installed under `/usr/local/lib/coderabbit` and symlinked at `/usr/local/bin/coderabbit` and `/usr/local/bin/cr`, accessible across all orchestrators.
- **Shared Skills:** `coderabbitai/skills` is pinned to `CODERABBIT_SKILLS_REF` (`v1.2.2`) in `~/.local/share/agentic/skills/coderabbitai`.
- **Gentle Shell discovery:** `agentic-ctl orchestrator configure` symlinks discovered `SKILL.md` directories into `~/.gentle-shell/agent/skills/` (standalone mode) or `~/.pi/agent/skills/` (linked mode, `GENTLE_SHELL_MODE=linked`).
- **Agent-readable reviews (bounded cycles):**
  ```bash
  # Check uncommitted changes in agent-readable NDJSON format:
  coderabbit review --agent --uncommitted
  ```
  Follow bounded implementation → review → fix cycles (e.g., max 2–3 passes per change), address critical/major findings first, stop once verified, and **require human approval + GitHub branch protection before merging pull requests**. Do not run unbounded autonomous review loops to avoid unexpected paid usage.
- **Shutdown safety:** Active `coderabbit review` processes are detected at both the adapter and host guard layers and prevent automatic shutdown and software updates.

## 6. Version Management, Independent Updates, and Rollback

Defaults live in `/usr/local/lib/agentic/versions.env` (see [scripts/versions.env](../scripts/versions.env)). Override pins per host in `/etc/agentic/versions.env` or per user in `~/.config/agentic/versions.override.env`:

```bash
cat >~/.config/agentic/versions.override.env <<'EOF'
PI_VERSION=1.2.0
GENTLE_SHELL_VERSION=5.3.0
CODEX_VERSION=0.177.3
CODERABBIT_SKILLS_REF=v1.2.2
EOF
```

### Independent Component Operations
Updates automatically refuse to run if active agent workloads or CodeRabbit reviews are detected (no automatic updates run on EC2 startup):

```bash
# Update a single user component cleanly:
agentic-ctl update pi
agentic-ctl update codex
agentic-ctl update engram
agentic-ctl update coderabbit-skills

# Update OS-level components via Session Manager:
sudo agentic-ctl update coderabbit-cli
sudo agentic-ctl update gh

# Disable a component (for example CodeRabbit Skills) without affecting other tools:
printf 'ENABLE_CODERABBIT_SKILLS=false\n' >>~/.config/agentic/components.override.env
agentic-ctl remove coderabbit-skills

# Inspect health and version history:
agentic-ctl health all
agentic-ctl history pi
```

### Controlled Rollback Strategy
Every install/update records its version in `~/.local/share/agentic/history/<component>.history`. Versioned binaries (Node, Engram, `gentle-shell-server`) retain prior directories for instant symlink switch-back, and npm/Git components reinstall the prior pinned version while preserving repositories, credentials, configurations, sessions, and Engram memory:

```bash
# Roll back to the immediately preceding recorded version:
agentic-ctl rollback pi
agentic-ctl rollback coderabbit-skills

# Or roll back to an explicit pinned version:
agentic-ctl rollback node 22.24.0
sudo agentic-ctl rollback coderabbit-cli 0.9.9
```

## 7. Scheduling, Activity-Aware Shutdown, and Manual Overrides

- **Startup:** AWS EventBridge Scheduler calls `ec2:StartInstances` at `start_time` (`09:00` `America/Guayaquil`, Mon–Sun by default). Updating `schedule_enabled`, `start_time`, `schedule_timezone`, or `schedule_days` in Terraform updates only EventBridge Scheduler without recreating EC2.
- **Activity-aware shutdown:** The host `agentic-shutdown-guard.timer` checks every `shutdown_retry_minutes` (default `5`) starting at `stop_time` (`00:00`) until all workloads have been idle for `shutdown_idle_minutes` (default `10`) consecutive minutes, cancels pending retries once `start_time` begins, and fails closed on missing, stale, malformed, or incomplete activity telemetry.
- **Why automatic shutdown is disabled by default:** Gentle Shell currently lacks a task admission control (`drain`) API. Accordingly, `graceful_shutdown_enabled` and `ALLOW_BEST_EFFORT_NO_DRAIN` both default to `false`, and `shutdown-guard.sh` refuses automatic poweroff whenever the active adapter reports `safe_for_auto_shutdown != true`.
- **Optional best-effort opt-in (root-only):** When running `gentle-shell-server` (`ENABLE_GENTLE_SHELL_SERVER=true`), the Gentle Shell adapter inspects `gentle-shell-server list --json`, `gentle-shell.agent-status/v1` files, and active `coderabbit`/`cr review` processes, failing closed on any active/blocked session or probe error. An operator who accepts the small race window of no `drain` admission control can explicitly opt in as `root` via `sudo agentic-schedule configure --stop 21:00 --graceful-shutdown true --allow-best-effort-no-drain true`. All fail-closed checks, the 10-minute consecutive idle streak, and the final re-check immediately before poweroff remain enforced.

### In-Place Schedule Changes & Overrides (No EC2 Recreation)
```bash
# Inspect current policy and dry-run the shutdown guard:
sudo agentic-schedule status
sudo agentic-schedule dry-run --ignore-window

# Change host shutdown window or retry/idle thresholds in place:
sudo agentic-schedule configure --start 08:30 --stop 23:30 --days MON,TUE,WED,THU,FRI --retry-minutes 5 --idle-minutes 15

# Temporarily postpone automatic shutdown (e.g., 120 minutes or indefinite):
sudo agentic-schedule hold 120
sudo agentic-schedule clear-hold

# Disable/enable graceful shutdown timer:
sudo agentic-schedule disable
sudo agentic-schedule enable

# Explicit manual operator shutdown override (cleanly stops orchestrator & stops EC2):
sudo agentic-schedule shutdown-now --reason "finished work early"

# Manual EC2 start/stop from your local workstation via AWS CLI:
aws ec2 start-instances --region us-east-1 --instance-ids "$(terraform output -raw instance_id)"
aws ec2 stop-instances  --region us-east-1 --instance-ids "$(terraform output -raw instance_id)"
```
Check shutdown decision logs anytime at `/var/log/agentic-shutdown.log` and `journalctl -t agentic-shutdown-guard`.

## 8. Backup, Recovery, and Updating Host Scripts

- **Backup:** Push Git branches regularly. Back up `/home/developer/.engram/`, `/home/developer/.gentle-shell/`, and `/home/developer/.config/agentic/` via encrypted EBS snapshots or encrypted off-host archives (treat backups containing home directories and credentials as sensitive).
- **In-place script sync & upgrading an existing host (no EC2 recreation):** Because `aws_instance.this` ignores `user_data_base64` changes after first boot, when upgrading an existing stack that previously used EventBridge cloud-side `StopInstances`, first copy updated scripts from `scripts/` into `/usr/local/lib/agentic/` as `root` via Session Manager, run `bash -n`, ensure `0755` (`0644` for `versions.env`), install the three entrypoints (`sudo ln -sfn /usr/local/lib/agentic/agentic-ctl /usr/local/bin/agentic-ctl`, `sudo ln -sfn /usr/local/lib/agentic/scheduling/schedule-ctl.sh /usr/local/bin/agentic-schedule`, `sudo ln -sfn /usr/local/lib/agentic/scheduling/shutdown-guard.sh /usr/local/bin/agentic-shutdown-guard`), seed `/etc/agentic/{schedule,orchestrator,components}.env`, and run `sudo agentic-schedule apply` **before** applying the Terraform change that removes the legacy EventBridge stop schedule. Note that `modules/operations/schedule.tf` includes a `moved` block migrating `aws_scheduler_schedule.workstation["start"]` to `aws_scheduler_schedule.start[0]` in place.
- **Recovery:** If cloud-init failed on first boot, inspect `/var/log/cloud-init-output.log` from Session Manager and re-run `sudo /usr/local/bin/agentic-bootstrap-host <region>`.

## 9. Runtime EC2 Verification Checklist

Static checks and unit tests do **not** prove live cloud or upstream integration. After deploying an EC2 instance, verify:
1. SSM Session Manager login succeeds; inbound SSH over public IP fails (zero ingress).
2. Non-root IMDS access (`curl -s --max-time 2 http://169.254.169.254/latest/meta-data/` as `developer`) is rejected.
3. Tailscale enrollment succeeds; `ssh developer@agentic-dev` works from desktop and mobile.
4. `agentic-ctl install user` and `agentic-ctl health all` pass; `docker run --rm hello-world` works under rootless context.
5. `codex login --device-auth` authenticates with your ChatGPT subscription (`codex login status`).
6. `coderabbit auth login` and `coderabbit auth status --agent` return `authenticated: true`.
7. Inside an actual **Gentle Shell session**, verify `coderabbit --version` is accessible and CodeRabbit skills are discovered (for example via `/skill:code-review` or skill listing in both standalone and linked configurations).
8. If `ENABLE_GENTLE_SHELL_SERVER=true`, verify `gentle-shell-server status` and private Tailscale Serve HTTPS access from desktop/mobile.
9. Perform a manual EC2 stop/start cycle and verify `~/workspace/repos`, `~/.engram`, credentials, Tailscale identity, and `agentic-orchestrator.service` auto-start survive intact.
10. Verify EventBridge Scheduler triggers `StartInstances` at `start_time` with zero `InvocationDroppedCount` alarms.

## 10. Troubleshooting

- **`systemctl --user` fails over Tailscale SSH:** Export `XDG_RUNTIME_DIR="/run/user/$(id -u)"` and `DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"`, and confirm `loginctl show-user developer -p Linger` is `Linger=yes`.
- **`gentle-shell-server` cannot find `gentle-shell` or `node`:** Re-run `agentic-ctl orchestrator configure` to recreate `~/.config/systemd/user/gentle-shell-server.service.d/path.conf` and reload user systemd.
- **Updates refused with active workload error:** Finish running agent sessions/CodeRabbit reviews, inspect `agentic-ctl orchestrator activity`, or pass `--force` only when intentionally overriding.
- **Shutdown guard keeps postponing:** Inspect `/var/log/agentic-shutdown.log` for the exact reason (such as `GRACEFUL_SHUTDOWN_ENABLED=false`, `adapter unsafe for auto-shutdown`, active session/review, stale status file, or active hold).
