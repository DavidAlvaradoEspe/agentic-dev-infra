#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/scripts/test_helpers.sh
source "${REPO_ROOT}/tests/scripts/test_helpers.sh"

printf '=== Suite: Orchestrator Contract, Selection, Switching & Gentle Shell Integration ===\n'
setup_sandbox
trap teardown_sandbox EXIT

# Mock npm inside AGENTIC_USER_BIN_DIR so it precedes /usr/local/bin/npm on CI runners.
cat >"${AGENTIC_USER_BIN_DIR}/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$1" == "install" ]]; then
  ver="${*: -1}"; ver="${ver##*@}"
  printf '#!/usr/bin/env bash\nif [[ "${1:-}" == "--version" ]]; then echo "%s"; exit 0; fi\nexit 0\n' "$ver" >"${AGENTIC_USER_BIN_DIR}/gentle-shell"
  chmod +x "${AGENTIC_USER_BIN_DIR}/gentle-shell"
elif [[ "$1" == "list" ]]; then
  [[ -x "${AGENTIC_USER_BIN_DIR}/gentle-shell" ]]
elif [[ "$1" == "uninstall" ]]; then
  rm -f "${AGENTIC_USER_BIN_DIR}/gentle-shell"
fi
EOF
chmod +x "${AGENTIC_USER_BIN_DIR}/npm"

# 1. Verify Gentle Shell adapter metadata & fail-closed drain contract.
meta="$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator metadata)"
assert_eq "gentle-shell" "$(printf '%s' "$meta" | jq -r '.name')" "Default orchestrator is gentle-shell"
assert_eq "false" "$(printf '%s' "$meta" | jq -r '.safe_for_auto_shutdown')" "Gentle Shell reports safe_for_auto_shutdown=false"
assert_eq "false" "$(printf '%s' "$meta" | jq -r '.admission_control_supported')" "Gentle Shell reports admission_control_supported=false"

if "${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator drain >/dev/null 2>&1; then
  fail "Gentle Shell drain must return non-zero (unsupported)"
else
  pass "Gentle Shell drain fails closed (unsupported)"
fi

# 2. Verify CodeRabbit Skills registration in BOTH standalone and linked Gentle Shell modes,
# including preserving unrelated user symlinks without failing cleanup.
mkdir -p "${AGENTIC_USER_DATA_DIR}/skills/coderabbitai/skills/code-review" "${HOME}/custom-skill" "${HOME}/.gentle-shell/agent/skills"
printf '%s\n' "---" "name: code-review" "---" >"${AGENTIC_USER_DATA_DIR}/skills/coderabbitai/skills/code-review/SKILL.md"
ln -sfn "${HOME}/custom-skill" "${HOME}/.gentle-shell/agent/skills/z-unrelated"
"${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator install
"${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator configure
assert_file_exists "${HOME}/.gentle-shell/agent/skills/code-review/SKILL.md" "Standalone mode registers CodeRabbit skill in ~/.gentle-shell/agent/skills"
assert_file_exists "${HOME}/.gentle-shell/agent/skills/z-unrelated" "Unrelated user skill symlink preserved during configure"
if "${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator health; then
  pass "Gentle Shell health passes with skills discovered"
else
  fail "Gentle Shell health should pass with skills discovered"
fi

printf 'GENTLE_SHELL_MODE=linked\n' >"${AGENTIC_USER_CONFIG_DIR}/versions.override.env"
"${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator configure
assert_file_exists "${HOME}/.pi/agent/skills/code-review/SKILL.md" "Linked mode registers CodeRabbit skill in ~/.pi/agent/skills"

# 3. Verify Gentle Shell activity probe parses gentle-shell.agent-status/v1 accurately.
export AGENTIC_MOCK_NOW_EPOCH=1765500000
status_dir="${HOME}/.gentle-shell/agent-status"
mkdir -p "$status_dir"
cat >"${status_dir}/sess1.json" <<'EOF'
{"schema":"gentle-shell.agent-status/v1","agent":"gentle-shell","session":"s1","pid":1234,"cwd":"/home/developer/workspace/repos/app","state":"working","updatedAt":1765499995}
EOF
act="$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator activity)"
assert_eq "active" "$(printf '%s' "$act" | jq -r '.status')" "Working gentle-shell.agent-status/v1 reports active"
assert_eq "1" "$(printf '%s' "$act" | jq -r '.active_sessions')" "Working status increments active_sessions"

cat >"${status_dir}/sess1.json" <<'EOF'
{"schema":"gentle-shell.agent-status/v1","agent":"gentle-shell","session":"s1","pid":1234,"cwd":"/home/developer/workspace/repos/app","state":"blocked","updatedAt":1765499995}
EOF
act="$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator activity)"
assert_eq "1" "$(printf '%s' "$act" | jq -r '.pending_approvals')" "Blocked status increments pending_approvals"

# Stale status file fails closed to unknown.
cat >"${status_dir}/sess1.json" <<'EOF'
{"schema":"gentle-shell.agent-status/v1","agent":"gentle-shell","session":"s1","pid":1234,"cwd":"/home/developer/workspace/repos/app","state":"idle","updatedAt":1765499000}
EOF
act="$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator activity)"
assert_eq "unknown" "$(printf '%s' "$act" | jq -r '.status')" "Stale gentle-shell status file fails closed to unknown"
rm -f "${status_dir}/sess1.json"

# 4. Switching orchestrator and uninstalling Gentle Shell preserves shared repos, memory, credentials, and Gentle Shell state!
printf 'repo-data\n' >"${AGENTIC_WORKSPACE_DIR}/repos/shared.txt"
mkdir -p "${HOME}/.engram" "${HOME}/.gentle-shell/sessions" "${HOME}/.codex"
printf 'engram-mem\n' >"${HOME}/.engram/memory.db"
printf 'gs-session\n' >"${HOME}/.gentle-shell/sessions/hist.jsonl"
printf 'codex-cred\n' >"${HOME}/.codex/auth.json"

create_mock_adapter "alt-orchestrator"
"${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator use alt-orchestrator >/dev/null
assert_eq "alt-orchestrator" "$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator show)" "Orchestrator selection switched to alt-orchestrator"
assert_file_exists "${AGENTIC_WORKSPACE_DIR}/repos/shared.txt" "Shared repositories preserved on orchestrator switch"
assert_file_exists "${HOME}/.engram/memory.db" "Engram memory preserved on orchestrator switch"
assert_file_exists "${HOME}/.gentle-shell/sessions/hist.jsonl" "Previous orchestrator data preserved on switch"
assert_file_exists "${HOME}/.codex/auth.json" "Credentials preserved on orchestrator switch"

# Uninstalling Gentle Shell binaries does NOT delete persistent data.
"${AGENTIC_LIB_DIR}/orchestrators/gentle-shell/adapter.sh" uninstall
assert_file_missing "${AGENTIC_USER_BIN_DIR}/gentle-shell" "Gentle Shell binary uninstalled"
assert_file_exists "${HOME}/.gentle-shell/sessions/hist.jsonl" "Gentle Shell persistent sessions preserved after uninstall"
assert_file_exists "${AGENTIC_WORKSPACE_DIR}/repos/shared.txt" "Shared repos preserved after Gentle Shell uninstall"

# 5. Invoking agentic-ctl through a symlink resolves AGENTIC_LIB_DIR automatically,
# and rolling back an inactive orchestrator adapter dispatches cleanly without changing active selection.
ln -sfn "${AGENTIC_LIB_DIR}/agentic-ctl" "${AGENTIC_SYSTEM_BIN_DIR}/agentic-ctl"
sym_orch="$(env -u AGENTIC_LIB_DIR "${AGENTIC_SYSTEM_BIN_DIR}/agentic-ctl" orchestrator show)"
assert_eq "alt-orchestrator" "$sym_orch" "Symlinked agentic-ctl resolves library path when AGENTIC_LIB_DIR is unset"

now_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat >"${AGENTIC_STATE_DIR}/mock-alt-orchestrator/activity.json" <<EOF
{"schema":"agentic.activity/v1","orchestrator":"alt-orchestrator","timestamp":"${now_iso}","status":"idle","active_sessions":0,"subagents":0,"background_jobs":0,"queued_tasks":0,"pending_approvals":0,"active_reviews":0,"safe_for_auto_shutdown":true,"admission_control_supported":true,"reasons":[]}
EOF
"${AGENTIC_LIB_DIR}/agentic-ctl" rollback gentle-shell 5.3.0 >/dev/null
assert_eq "5.3.0" "$("${AGENTIC_USER_BIN_DIR}/gentle-shell" --version)" "Rollback dispatches to inactive validated adapter gentle-shell"
assert_eq "alt-orchestrator" "$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator show)" "Inactive adapter rollback preserves active orchestrator selection"

# 6. Verify gentle-shell-server list --json activity inspection (idle, working, blocked, malformed).
printf 'ENABLE_GENTLE_SHELL_SERVER=true\n' >"${AGENTIC_USER_CONFIG_DIR}/components.override.env"
cat >"${AGENTIC_USER_BIN_DIR}/gentle-shell-server" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "list" && "${2:-}" == "--json" ]]; then
  cat "${AGENTIC_STATE_DIR}/mock-gs-server.json"
  exit 0
fi
exit 0
EOF
chmod +x "${AGENTIC_USER_BIN_DIR}/gentle-shell-server"
printf '[{"id":"1","state":"idle","title":"t","cwd":"/tmp"}]\n' >"${AGENTIC_STATE_DIR}/mock-gs-server.json"
act="$(env -u AGENTIC_MOCK_RPC_PROCS "${AGENTIC_LIB_DIR}/orchestrators/gentle-shell/adapter.sh" activity)"
assert_eq "idle" "$(printf '%s' "$act" | jq -r '.status')" "gentle-shell-server idle session reports idle"
printf '[{"id":"1","state":"working","title":"t","cwd":"/tmp"}]\n' >"${AGENTIC_STATE_DIR}/mock-gs-server.json"
act="$(env -u AGENTIC_MOCK_RPC_PROCS "${AGENTIC_LIB_DIR}/orchestrators/gentle-shell/adapter.sh" activity)"
assert_eq "active" "$(printf '%s' "$act" | jq -r '.status')" "gentle-shell-server working session reports active"
printf '[{"id":"1","state":"blocked","title":"t","cwd":"/tmp"}]\n' >"${AGENTIC_STATE_DIR}/mock-gs-server.json"
act="$(env -u AGENTIC_MOCK_RPC_PROCS "${AGENTIC_LIB_DIR}/orchestrators/gentle-shell/adapter.sh" activity)"
assert_eq "1" "$(printf '%s' "$act" | jq -r '.pending_approvals')" "gentle-shell-server blocked session increments pending_approvals"
printf 'not-json' >"${AGENTIC_STATE_DIR}/mock-gs-server.json"
act="$(env -u AGENTIC_MOCK_RPC_PROCS "${AGENTIC_LIB_DIR}/orchestrators/gentle-shell/adapter.sh" activity)"
assert_eq "unknown" "$(printf '%s' "$act" | jq -r '.status')" "Malformed gentle-shell-server JSON fails closed to unknown"

finish_suite
