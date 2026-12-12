#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/scripts/test_helpers.sh
source "${REPO_ROOT}/tests/scripts/test_helpers.sh"

printf '=== Suite: Lifecycle, Version Pinning, Idempotency, Health & Rollback ===\n'
setup_sandbox
trap teardown_sandbox EXIT

# Mock npm inside AGENTIC_USER_BIN_DIR so it precedes /usr/local/bin/npm on CI runners.
cat >"${AGENTIC_USER_BIN_DIR}/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >>"${AGENTIC_STATE_DIR}/npm.log"
if [[ "$1" == "install" ]]; then
  spec="${*: -1}"
  pkg="${spec%@*}"
  ver="${spec##*@}"
  bin=""
  case "$pkg" in
    @earendil-works/pi-coding-agent) bin="pi" ;;
    @openai/codex) bin="codex" ;;
    gentle-pi) bin="gentle-shell" ;;
  esac
  if [[ -n "$bin" ]]; then
    printf '#!/usr/bin/env bash\nif [[ "${1:-}" == "--version" ]]; then echo "%s"; exit 0; fi\nexit 0\n' "$ver" >"${AGENTIC_USER_BIN_DIR}/${bin}"
    chmod +x "${AGENTIC_USER_BIN_DIR}/${bin}"
  fi
elif [[ "$1" == "list" ]]; then
  pkg="${*: -1}"
  case "$pkg" in
    @earendil-works/pi-coding-agent) [[ -x "${AGENTIC_USER_BIN_DIR}/pi" ]] ;;
    @openai/codex) [[ -x "${AGENTIC_USER_BIN_DIR}/codex" ]] ;;
    gentle-pi) [[ -x "${AGENTIC_USER_BIN_DIR}/gentle-shell" ]] ;;
    *) exit 1 ;;
  esac
elif [[ "$1" == "uninstall" ]]; then
  if [[ -f "${AGENTIC_STATE_DIR}/npm_uninstall_fail" ]]; then exit 1; fi
  pkg="${*: -1}"
  case "$pkg" in
    @earendil-works/pi-coding-agent) rm -f "${AGENTIC_USER_BIN_DIR}/pi" ;;
    @openai/codex) rm -f "${AGENTIC_USER_BIN_DIR}/codex" ;;
    gentle-pi) rm -f "${AGENTIC_USER_BIN_DIR}/gentle-shell" ;;
  esac
fi
EOF
chmod +x "${AGENTIC_USER_BIN_DIR}/npm"

# 1. Version configuration & override precedence (and safe non-executing parser).
parser_marker="${SANDBOX}/should-never-run"
cat >"${AGENTIC_USER_CONFIG_DIR}/versions.override.env" <<EOF
PI_VERSION=1.3.5
CODEX_VERSION=0.200.0
INJECTED=\$(touch ${parser_marker})
EOF
"${AGENTIC_LIB_DIR}/components/pi.sh" install
assert_eq "1.3.5" "$("${AGENTIC_USER_BIN_DIR}/pi" --version)" "Version override installs pinned Pi 1.3.5"
assert_file_missing "$parser_marker" "Safe env parser does not execute shell command substitution"

# 2. Idempotency: re-running install when already at pinned version must not invoke npm again.
before_lines="$(wc -l <"${AGENTIC_STATE_DIR}/npm.log")"
"${AGENTIC_LIB_DIR}/components/pi.sh" install
after_lines="$(wc -l <"${AGENTIC_STATE_DIR}/npm.log")"
assert_eq "$before_lines" "$after_lines" "Pi install is idempotent when pinned version already installed"

# 3. Independent component install/update/remove without affecting unrelated components.
"${AGENTIC_LIB_DIR}/components/codex.sh" install
assert_eq "0.200.0" "$("${AGENTIC_USER_BIN_DIR}/codex" --version)" "Codex installs independently"
mkdir -p "${HOME}/.codex"
printf 'token-placeholder\n' >"${HOME}/.codex/auth.json"
"${AGENTIC_LIB_DIR}/components/codex.sh" remove
assert_file_missing "${AGENTIC_USER_BIN_DIR}/codex" "Codex binary removed independently"
assert_file_exists "${HOME}/.codex/auth.json" "Codex credentials preserved on remove"
assert_eq "1.3.5" "$("${AGENTIC_USER_BIN_DIR}/pi" --version)" "Removing Codex leaves Pi untouched"

# 4. Health check pass and fail behavior.
if "${AGENTIC_LIB_DIR}/components/pi.sh" health; then pass "Pi health passes when installed"
else fail "Pi health should pass when installed"; fi
if "${AGENTIC_LIB_DIR}/components/codex.sh" health; then fail "Codex health should fail when removed"
else pass "Codex health fails when removed"; fi

# 5. Local Git repo mock for CodeRabbit Skills pinning, discovery, and rollback.
mock_skills_repo="${SANDBOX}/coderabbit-skills-upstream"
mkdir -p "${mock_skills_repo}/skills/code-review" "${mock_skills_repo}/skills/autofix"
printf '%s\n' "---" "name: code-review" "---" "# Review v1" >"${mock_skills_repo}/skills/code-review/SKILL.md"
printf '%s\n' "---" "name: autofix" "---" "# Autofix v1" >"${mock_skills_repo}/skills/autofix/SKILL.md"
git -C "$mock_skills_repo" init -q
git -C "$mock_skills_repo" config user.email "test@example.com"
git -C "$mock_skills_repo" config user.name "Test"
git -C "$mock_skills_repo" add .
git -C "$mock_skills_repo" commit -q -m "v1.2.2"
git -C "$mock_skills_repo" tag v1.2.2
printf '%s\n' "---" "name: code-review" "---" "# Review v2" >"${mock_skills_repo}/skills/code-review/SKILL.md"
git -C "$mock_skills_repo" add .
git -C "$mock_skills_repo" commit -q -m "v1.3.0"
git -C "$mock_skills_repo" tag v1.3.0

cat >>"${AGENTIC_USER_CONFIG_DIR}/versions.override.env" <<EOF
CODERABBIT_SKILLS_REPO=${mock_skills_repo}
CODERABBIT_SKILLS_REF=v1.2.2
EOF
"${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" install
assert_eq "v1.2.2" "$("${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" version)" "CodeRabbit Skills pinned to v1.2.2"
assert_eq "2" "$("${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" list | wc -l | tr -d '[:space:]')" "Discovered 2 CodeRabbit skills"

# Upgrade skills to v1.3.0 and rollback to v1.2.2 cleanly.
sed -i 's/CODERABBIT_SKILLS_REF=v1.2.2/CODERABBIT_SKILLS_REF=v1.3.0/' "${AGENTIC_USER_CONFIG_DIR}/versions.override.env"
"${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" update
assert_eq "v1.3.0" "$("${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" version)" "CodeRabbit Skills updated to v1.3.0"

# 6. Prevent updates from interrupting active workloads (and allow once idle).
create_mock_adapter "mock-orch"
printf 'ORCHESTRATOR=mock-orch\n' >"${AGENTIC_USER_CONFIG_DIR}/orchestrator.override.env"
now_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat >"${AGENTIC_STATE_DIR}/mock-mock-orch/activity.json" <<EOF
{"schema":"agentic.activity/v1","orchestrator":"mock-orch","timestamp":"${now_iso}","status":"active","active_sessions":1,"subagents":0,"background_jobs":0,"queued_tasks":0,"pending_approvals":0,"active_reviews":0,"safe_for_auto_shutdown":true,"admission_control_supported":true,"reasons":["working"]}
EOF
if "${AGENTIC_LIB_DIR}/agentic-ctl" update pi >/dev/null 2>&1; then
  fail "Update must fail when active agent workloads are running"
else
  pass "Update refused while active agent workloads are running"
fi

# Switch mock adapter to idle -> rollback succeeds and preserves persistent repo data.
printf 'keep-repo\n' >"${AGENTIC_WORKSPACE_DIR}/repos/myrepo.txt"
cat >"${AGENTIC_STATE_DIR}/mock-mock-orch/activity.json" <<EOF
{"schema":"agentic.activity/v1","orchestrator":"mock-orch","timestamp":"${now_iso}","status":"idle","active_sessions":0,"subagents":0,"background_jobs":0,"queued_tasks":0,"pending_approvals":0,"active_reviews":0,"safe_for_auto_shutdown":true,"admission_control_supported":true,"reasons":[]}
EOF
"${AGENTIC_LIB_DIR}/agentic-ctl" rollback coderabbit-skills
assert_eq "v1.2.2" "$("${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" version)" "Rollback restored CodeRabbit Skills to previous version v1.2.2"
assert_file_exists "${AGENTIC_WORKSPACE_DIR}/repos/myrepo.txt" "Rollback preserves shared repository data"

# 7. Pi upgrade + rollback via agentic-ctl, and reject rollback on unsupported APT components.
sed -i 's/PI_VERSION=1.3.5/PI_VERSION=1.4.0/' "${AGENTIC_USER_CONFIG_DIR}/versions.override.env"
"${AGENTIC_LIB_DIR}/agentic-ctl" update pi
assert_eq "1.4.0" "$("${AGENTIC_USER_BIN_DIR}/pi" --version)" "Pi updated cleanly when idle"
"${AGENTIC_LIB_DIR}/agentic-ctl" rollback pi
assert_eq "1.3.5" "$("${AGENTIC_USER_BIN_DIR}/pi" --version)" "Pi rolled back to recorded previous version 1.3.5"

if "${AGENTIC_LIB_DIR}/agentic-ctl" rollback gh 2.60.0 >/dev/null 2>&1; then
  fail "Rollback must reject APT component gh"
else
  pass "Rollback rejects unsupported APT component gh"
fi

# 8. Propagate real npm uninstall failures instead of masking them.
touch "${AGENTIC_STATE_DIR}/npm_uninstall_fail"
if "${AGENTIC_LIB_DIR}/components/pi.sh" remove >/dev/null 2>&1; then
  fail "npm uninstall failure must propagate"
else
  pass "npm uninstall failure propagates cleanly"
fi
rm -f "${AGENTIC_STATE_DIR}/npm_uninstall_fail"

# 9. Symbolic branch ref updates from fetched remote and records immutable SHA for rollback.
git -C "$mock_skills_repo" checkout -q -b main 2>/dev/null || git -C "$mock_skills_repo" checkout -q main
c1="$(git -C "$mock_skills_repo" rev-parse HEAD)"
sed -i 's/CODERABBIT_SKILLS_REF=.*/CODERABBIT_SKILLS_REF=main/' "${AGENTIC_USER_CONFIG_DIR}/versions.override.env"
"${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" install
printf '%s\n' "---" "name: code-review" "---" "# Review v3" >"${mock_skills_repo}/skills/code-review/SKILL.md"
git -C "$mock_skills_repo" add .
git -C "$mock_skills_repo" commit -q -m "advance main"
c2="$(git -C "$mock_skills_repo" rev-parse HEAD)"
"${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" update
assert_eq "$c2" "$(git -C "${AGENTIC_USER_DATA_DIR}/skills/coderabbitai" rev-parse HEAD)" "Branch ref update fetches remote HEAD"
"${AGENTIC_LIB_DIR}/agentic-ctl" rollback coderabbit-skills
assert_eq "$c1" "$(git -C "${AGENTIC_USER_DATA_DIR}/skills/coderabbitai" rev-parse HEAD)" "Branch ref rollback restores exact prior commit SHA"

finish_suite
