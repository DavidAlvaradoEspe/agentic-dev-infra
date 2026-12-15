# Orchestrator Contract and Adapter Guide

`agentic-dev-infra` treats the agent orchestrator as a swappable adapter behind a minimal shell script contract. Shared tooling (`git`, `gh`, `docker`, `tailscale`, `node`, `pi`, `engram`, `codex`, `coderabbit-cli`, `coderabbit-skills`), repositories (`~/workspace/repos`), worktrees (`~/workspace/worktrees`), and the activity-aware shutdown guard never depend on Gentle Shell internals.

## 1. Orchestrator Lifecycle Contract

Every adapter lives at:
```text
scripts/orchestrators/<name>/adapter.sh
```
(installed on the host at `/usr/local/lib/agentic/orchestrators/<name>/adapter.sh`, executable `0755`).

Each adapter MUST implement the following subcommands:

| Subcommand | Contract |
| --- | --- |
| `metadata` | Print JSON (`agentic.orchestrator-metadata/v1`) containing `name`, `version_pin`, `activity_coverage` (`complete\|partial\|none`), `admission_control_supported` (`bool`), `safe_for_auto_shutdown` (`bool`), and `state_dirs`. |
| `install` | Idempotently install pinned orchestrator binaries (respecting `AGENTIC_TARGET_VERSION` for rollbacks and verifying checksums wherever upstream provides them). Record version in rollback history. |
| `update` | Idempotently upgrade binaries without deleting user config, sessions, credentials, or shared repos. |
| `uninstall` | Stop orchestrator services and remove orchestrator binaries and managed skill symlinks **only**. MUST NOT delete orchestrator state directories, repositories, credentials, or Engram memory. |
| `configure` | Apply orchestrator configuration, register shared skills (e.g., from `components/coderabbit-skills.sh list`) into orchestrator-specific directories, and install systemd user drop-ins if needed. |
| `start` / `stop` | Start/stop orchestrator background services on EC2 boot/shutdown (`agentic-orchestrator.service`). |
| `health` | Exit `0` when binaries, required skills, and optional services are healthy; non-zero otherwise. |
| `activity` | Print normalized `agentic.activity/v1` JSON (schema below). Fail closed on stale/malformed state. |
| `drain` | Engage task admission control to reject new tasks during final shutdown transition. Exit `0` only if truly supported and active; exit non-zero (e.g., `2`) if unsupported (forces shutdown guard to fail closed). |
| `resume` | Release task admission control if shutdown is aborted or dry-run finishes. |

### Normalized Activity Schema (`agentic.activity/v1`)

```json
{
  "schema": "agentic.activity/v1",
  "orchestrator": "example-orchestrator",
  "timestamp": "2026-12-12T05:05:00Z",
  "status": "idle",
  "active_sessions": 0,
  "subagents": 0,
  "background_jobs": 0,
  "queued_tasks": 0,
  "pending_approvals": 0,
  "active_reviews": 0,
  "activity_coverage": "complete",
  "admission_control_supported": true,
  "safe_for_auto_shutdown": true,
  "reasons": []
}
```

**Fail-closed rules enforced by `shutdown-guard.sh`:**
- `status` MUST be `"idle"`, every integer counter MUST be `0`, `timestamp` MUST be fresh (`<= 30s`), AND both `safe_for_auto_shutdown` and `admission_control_supported` MUST be `true`.
- Only set `safe_for_auto_shutdown: true` and `admission_control_supported: true` if your orchestrator authoritatively tracks top-level sessions, subagents, queued tasks, background jobs, and pending human approvals **and** implements real admission control in `drain`.

## 2. Built-In Adapters & Switching Orchestrators

| Adapter | CLI | CodeRabbit Skills Path | Account Login / API Key |
| --- | --- | --- | --- |
| `gentle-shell` *(default)* | `gentle-shell` (+ optional `gentle-shell-server`) | `~/.gentle-shell/agent/skills` or `~/.pi/agent/skills` | `/login` inside Gentle Shell |
| `antigravity` | `agy` | `~/.gemini/skills` | `agy login --no-browser` (Google AI Pro/Free/Ultra) or `GEMINI_API_KEY` |
| `claude-code` | `claude` | `~/.claude/skills` | `claude auth login` (Claude Pro/Max) or `ANTHROPIC_API_KEY` |
| `codex` | `codex` | `~/.agents/skills` | `codex login --device-auth` (ChatGPT plan) or `OPENAI_API_KEY` |

You can also install and run all four CLIs side-by-side and switch interactively from any phone or desktop terminal via `agentic-home`.

```bash
# Show active orchestrator and list installed adapters:
agentic-ctl orchestrator show
agentic-ctl orchestrator list

# Switch active orchestrator in place (stops previous services, preserves all data & shared tools):
agentic-ctl orchestrator use <new-orchestrator>
agentic-ctl orchestrator install
agentic-ctl orchestrator configure
agentic-ctl orchestrator start
agentic-ctl orchestrator health
```

Switching does **not** recreate EC2, reinstall shared developer tooling, touch `~/workspace/repos`, or delete the previous orchestrator's data (`~/.gentle-shell`, `~/.pi`).

## 3. Implementing and Registering a New Adapter

1. Create `scripts/orchestrators/<name>/adapter.sh` (using [scripts/orchestrators/gentle-shell/adapter.sh](../scripts/orchestrators/gentle-shell/adapter.sh) as a template).
2. Add pinned version/checksum variables to [scripts/versions.env](../scripts/versions.env) and source `scripts/lib/common.sh`.
3. Implement all contract subcommands (`metadata`, `install`, `update`, `uninstall`, `configure`, `start`, `stop`, `health`, `activity`, `drain`, `resume`).
4. Add contract tests in `tests/scripts/test_orchestrator.sh` and validate with `bash tests/scripts/run-tests.sh` and `shellcheck`.
5. Deploy to an existing EC2 host by copying `adapter.sh` to `/usr/local/lib/agentic/orchestrators/<name>/adapter.sh` (`chmod 0755`), then run `agentic-ctl orchestrator use <name>` (or set `orchestrator = "<name>"` in `terraform.tfvars` for new stacks).

## 4. Replacing Gentle Shell with `JarvisAIGeorge`

[`georgewangyu/JarvisAIGeorge`](https://github.com/georgewangyu/JarvisAIGeorge) is a FirstMate-derived multi-agent engine ("talk to one agent, ship with a crew") that coordinates supervising and worker agents over terminal multiplexers (`Herdr`/`tmux`) and SSH.

### Key Architectural Differences to Account For
- **Shared tooling stays intact:** Git, `gh`, rootless Docker, Tailscale, Node, Codex, and CodeRabbit CLI remain installed and authenticated without reinstallation.
- **Repositories remain accessible:** `~/workspace/repos` stays untouched. Note that `JarvisAIGeorge` defaults to shared checkouts with Git worktrees as opt-in; keep `~/workspace/worktrees` for explicit opt-in parallel branches.
- **Remote access limitations:** `JarvisAIGeorge` does not ship a dedicated GPUI desktop app or mobile PWA server equivalent to `gentle-shell-server`. Continue using **Tailscale SSH** + `Herdr`/`tmux` from desktop and mobile SSH clients.
- **Data portability:** Do **not** assume Gentle Shell session logs (`~/.gentle-shell`) or Engram memory schemas map directly into `JarvisAIGeorge`'s controller state/journals. Leave `~/.gentle-shell` intact on disk while storing `JarvisAIGeorge` state in its own directory.
- **Activity detection & shutdown guard:** Until a `jarvis` adapter implements verified visibility into supervising agents, worker sessions, queues, approvals, and task admission control (`drain`), set `safe_for_auto_shutdown: false` and `admission_control_supported: false` so `shutdown-guard.sh` continues to fail closed.

### Migration Procedure (Zero EC2 Recreation)
1. Implement and install `/usr/local/lib/agentic/orchestrators/jarvis/adapter.sh` following Section 3 above (installing `JarvisAIGeorge` and any `Herdr` runtime dependency at a pinned commit/tag, and registering CodeRabbit Skills where `JarvisAIGeorge` discovers agent skills).
2. Switch without deleting Gentle Shell data:
   ```bash
   agentic-ctl orchestrator stop
   agentic-ctl orchestrator use jarvis
   agentic-ctl orchestrator install
   agentic-ctl orchestrator configure
   agentic-ctl orchestrator start
   agentic-ctl orchestrator health
   ```
3. Optionally remove Gentle Shell binaries once verified (persistent data under `~/.gentle-shell` and `~/.pi` is preserved):
   ```bash
   /usr/local/lib/agentic/orchestrators/gentle-shell/adapter.sh uninstall
   ```
4. To switch back at any time, run `agentic-ctl orchestrator use gentle-shell && agentic-ctl orchestrator install && agentic-ctl orchestrator configure && agentic-ctl orchestrator start`.
