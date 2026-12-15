#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/scripts/test_helpers.sh
source "${REPO_ROOT}/tests/scripts/test_helpers.sh"

printf '=== Suite: Multi-Orchestrator Adapters (Antigravity, Claude Code, Codex) & agentic-home ===\n'
setup_sandbox
trap teardown_sandbox EXIT

# Seed a fake CodeRabbit skill for adapter skill-registration checks.
mkdir -p "${AGENTIC_USER_DATA_DIR}/skills/coderabbitai/skills/code-review"
printf '%s\n' "---" "name: code-review" "---" >"${AGENTIC_USER_DATA_DIR}/skills/coderabbitai/skills/code-review/SKILL.md"

# Mock CLIs (agy, claude, codex, gh, coderabbit) inside AGENTIC_USER_BIN_DIR.
cat >"${AGENTIC_USER_BIN_DIR}/agy" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "agy 1.4.2" ;;
  login) [[ "${2:-}" == "--status" || "${2:-}" == "--no-browser" ]] && exit 0 ;;
  *) printf 'AGY_RAN cwd=%s gemini=%s\n' "$PWD" "${GEMINI_API_KEY:-}" ;;
esac
EOF
cat >"${AGENTIC_USER_BIN_DIR}/claude" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "2.1.0 (Claude Code)" ;;
  auth) [[ "${2:-}" == "status" ]] && exit 0 ;;
  *) printf 'CLAUDE_RAN cwd=%s anthropic=%s\n' "$PWD" "${ANTHROPIC_API_KEY:-}" ;;
esac
EOF
cat >"${AGENTIC_USER_BIN_DIR}/codex" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "codex-cli 0.177.3" ;;
  login) [[ "${2:-}" == "status" ]] && exit 0 ;;
  *) printf 'CODEX_RAN cwd=%s openai=%s\n' "$PWD" "${OPENAI_API_KEY:-}" ;;
esac
EOF
cat >"${AGENTIC_USER_BIN_DIR}/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "auth" && "${2:-}" == "status" ]]; then exit 0; fi
if [[ "${1:-}" == "repo" && "${2:-}" == "list" ]]; then
  printf 'DavidAlvaradoEspe/demo-app\nDavidAlvaradoEspe/noti-fe\n'
  exit 0
fi
if [[ "${1:-}" == "repo" && "${2:-}" == "clone" ]]; then
  mkdir -p "${4}"
  printf 'cloned %s\n' "${3}" >"${4}/README.md"
  exit 0
fi
exit 0
EOF
cat >"${AGENTIC_USER_BIN_DIR}/coderabbit" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "auth" && "${2:-}" == "status" ]]; then
  printf '{"authenticated":true}\n'; exit 0
fi
echo "0.9.9"
EOF
chmod +x "${AGENTIC_USER_BIN_DIR}"/{agy,claude,codex,gh,coderabbit}

# 1. Verify antigravity, claude-code, and codex adapters conform to the lifecycle contract.
for spec in \
  "antigravity:${HOME}/.gemini/skills" \
  "claude-code:${HOME}/.claude/skills" \
  "codex:${HOME}/.agents/skills"; do
  name="${spec%%:*}"; sdir="${spec#*:}"
  adapter="${AGENTIC_LIB_DIR}/orchestrators/${name}/adapter.sh"
  meta="$("$adapter" metadata)"
  assert_eq "$name" "$(printf '%s' "$meta" | jq -r '.name')" "${name} metadata name matches"
  assert_eq "false" "$(printf '%s' "$meta" | jq -r '.safe_for_auto_shutdown')" "${name} reports safe_for_auto_shutdown=false"
  "$adapter" configure >/dev/null
  assert_file_exists "${sdir}/code-review/SKILL.md" "${name} registers CodeRabbit skill in ${sdir}"
  if "$adapter" health; then pass "${name} health passes with binary + skill"; else fail "${name} health failed"; fi
  act_idle="$(AGENTIC_MOCK_CLI_PROCS=0 "$adapter" activity)"
  assert_eq "idle" "$(printf '%s' "$act_idle" | jq -r '.status')" "${name} reports idle when 0 CLI procs"
  act_busy="$(AGENTIC_MOCK_CLI_PROCS=2 "$adapter" activity)"
  assert_eq "active" "$(printf '%s' "$act_busy" | jq -r '.status')" "${name} reports active when 2 CLI procs"
  if "$adapter" drain >/dev/null 2>&1; then fail "${name} drain should fail closed"; else pass "${name} drain fails closed"; fi
done

# 2. Verify switching between orchestrators works and lists all 4 built-in adapters.
listed="$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator list)"
assert_contains "$listed" "antigravity" "orchestrator list includes antigravity"
assert_contains "$listed" "claude-code" "orchestrator list includes claude-code"
assert_contains "$listed" "codex" "orchestrator list includes codex"
assert_contains "$listed" "gentle-shell" "orchestrator list includes gentle-shell"

"${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator use antigravity >/dev/null
assert_eq "antigravity" "$("${AGENTIC_LIB_DIR}/agentic-ctl" orchestrator show)" "Switched active orchestrator to antigravity"

# 3. Verify agentic-home status, stdin-only secret storage (0600), repo listing, and safe launch.
status_out="$("${AGENTIC_LIB_DIR}/agentic-home" status)"
assert_contains "$status_out" "gh             logged in" "agentic-home status reports gh logged in"
assert_contains "$status_out" "coderabbit     logged in" "agentic-home status reports coderabbit logged in"
assert_contains "$status_out" "antigravity    logged in" "agentic-home status reports antigravity logged in"

printf 'sk-ant-test123\n' | "${AGENTIC_LIB_DIR}/agentic-home" set-secret ANTHROPIC_API_KEY >/dev/null
perm="$(stat -c '%a' "${AGENTIC_USER_CONFIG_DIR}/secrets.env")"
assert_eq "600" "$perm" "secrets.env created with strict 0600 permissions"
if printf 'bad\n' | "${AGENTIC_LIB_DIR}/agentic-home" set-secret UNSUPPORTED_KEY >/dev/null 2>&1; then
  fail "set-secret must reject unsupported key names"
else
  pass "set-secret rejects unsupported key names"
fi

mkdir -p "${AGENTIC_WORKSPACE_DIR}/repos/noti-fe"
repos_out="$("${AGENTIC_LIB_DIR}/agentic-home" repos)"
assert_contains "$repos_out" "noti-fe" "agentic-home repos lists cloned workspace repos"

# Launch inside simulated TMUX so exec_tool runs directly and proves secrets.env is injected cleanly.
launch_out="$(TMUX=1 "${AGENTIC_LIB_DIR}/agentic-home" launch noti-fe claude)"
assert_contains "$launch_out" "CLAUDE_RAN" "agentic-home launch executes selected CLI"
assert_contains "$launch_out" "noti-fe" "agentic-home launch enters repo working directory"
assert_contains "$launch_out" "anthropic=sk-ant-test123" "agentic-home launch injects 0600 secrets.env cleanly"

# 4. Verify interactive GitHub discover & clone flow (choose repo #1, then back out of tool picker).
printf '1\n0\n' | "${AGENTIC_LIB_DIR}/agentic-home" discover >/dev/null
assert_file_exists "${AGENTIC_WORKSPACE_DIR}/repos/demo-app/README.md" "agentic-home discover clones selected GitHub repo into ~/workspace/repos"

# 5. Regression: collision-resistant tmux session names (foo.bar vs foo_bar).
s1="$("${AGENTIC_LIB_DIR}/agentic-home" session-name foo.bar codex)"
s2="$("${AGENTIC_LIB_DIR}/agentic-home" session-name foo_bar codex)"
s1_again="$("${AGENTIC_LIB_DIR}/agentic-home" session-name foo.bar codex)"
assert_eq "$s1" "$s1_again" "tmux session identity is deterministic for repeated launches"
if [[ "$s1" != "$s2" ]]; then pass "tmux session identity prevents foo.bar vs foo_bar collision"
else fail "tmux session identity collided (${s1})"; fi

# 6. Regression: Antigravity API key login merges modelProvider=gemini, account login clears it while preserving other keys.
mkdir -p "${HOME}/.gemini/antigravity-cli"
printf '{"theme":"dark"}\n' >"${HOME}/.gemini/antigravity-cli/settings.json"
printf '2\ngemini-test-key\n' | "${AGENTIC_LIB_DIR}/agentic-home" login antigravity >/dev/null
assert_eq "gemini" "$(jq -r '.modelProvider' "${HOME}/.gemini/antigravity-cli/settings.json")" "Antigravity API key sets modelProvider=gemini"
assert_eq "dark" "$(jq -r '.theme' "${HOME}/.gemini/antigravity-cli/settings.json")" "Antigravity API key preserves existing settings"
printf '1\n' | "${AGENTIC_LIB_DIR}/agentic-home" login antigravity >/dev/null
assert_eq "null" "$(jq -r '.modelProvider // "null"' "${HOME}/.gemini/antigravity-cli/settings.json")" "Antigravity account login clears modelProvider override"
assert_eq "dark" "$(jq -r '.theme' "${HOME}/.gemini/antigravity-cli/settings.json")" "Antigravity account login preserves existing settings"

# 7. Regression: repo identity check distinguishes alice/api vs bob/api on same basename.
mkdir -p "${AGENTIC_WORKSPACE_DIR}/repos/api"
git -C "${AGENTIC_WORKSPACE_DIR}/repos/api" init -q
git -C "${AGENTIC_WORKSPACE_DIR}/repos/api" remote add origin "https://github.com/alice/api.git"
cat >"${AGENTIC_USER_BIN_DIR}/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "auth" && "${2:-}" == "status" ]]; then exit 0; fi
if [[ "${1:-}" == "repo" && "${2:-}" == "list" ]]; then printf 'bob/api\n'; exit 0; fi
if [[ "${1:-}" == "repo" && "${2:-}" == "clone" ]]; then
  mkdir -p "${4}"
  git -C "${4}" init -q
  git -C "${4}" remote add origin "https://github.com/${3}.git"
  printf 'cloned %s\n' "${3}" >"${4}/OWNER.txt"
  exit 0
fi
exit 0
EOF
chmod +x "${AGENTIC_USER_BIN_DIR}/gh"
printf '1\n0\n' | "${AGENTIC_LIB_DIR}/agentic-home" discover >/dev/null
assert_file_exists "${AGENTIC_WORKSPACE_DIR}/repos/bob--api/OWNER.txt" "Different-owner repo with colliding basename clones into distinct owner-qualified directory"

# 8. Regression: ensure_tool fails cleanly when adapter install fails (no configure/launch fallthrough).
rm -f "${AGENTIC_USER_BIN_DIR}/claude"
cat >"${AGENTIC_LIB_DIR}/orchestrators/claude-code/adapter.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "install" ]]; then exit 1; fi
if [[ "${1:-}" == "configure" ]]; then touch "${AGENTIC_STATE_DIR}/bad-configure-ran"; exit 0; fi
exit 0
EOF
chmod +x "${AGENTIC_LIB_DIR}/orchestrators/claude-code/adapter.sh"
if printf 'y\n' | TMUX=1 "${AGENTIC_LIB_DIR}/agentic-home" launch noti-fe claude >/dev/null 2>&1; then
  fail "launch must fail when adapter install fails"
else
  pass "launch stops immediately when adapter install fails"
fi
assert_file_missing "${AGENTIC_STATE_DIR}/bad-configure-ran" "configure is not called after failed adapter install"

# 9. Regression: claude-code passes AGENTIC_TARGET_VERSION to installer; antigravity caches & fails closed on uncached rollback.
cp "${REPO_ROOT}/scripts/orchestrators/claude-code/adapter.sh" "${AGENTIC_LIB_DIR}/orchestrators/claude-code/adapter.sh"
chmod +x "${AGENTIC_LIB_DIR}/orchestrators/claude-code/adapter.sh"
cat >"${AGENTIC_STATE_DIR}/mock-claude-install.sh" <<'EOF'
#!/usr/bin/env bash
ver="${1:-2.9.9}"
printf '#!/usr/bin/env bash\necho "%s (Claude Code)"\n' "$ver" >"${AGENTIC_USER_BIN_DIR}/claude"
chmod +x "${AGENTIC_USER_BIN_DIR}/claude"
EOF
cat >"${AGENTIC_USER_BIN_DIR}/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "-o" ]]; then out="$2"; shift 2; else shift; fi
done
cp "${AGENTIC_STATE_DIR}/mock-claude-install.sh" "$out"
EOF
chmod +x "${AGENTIC_USER_BIN_DIR}/curl"
AGENTIC_TARGET_VERSION="2.0.5" "${AGENTIC_LIB_DIR}/orchestrators/claude-code/adapter.sh" install >/dev/null
assert_eq "2.0.5 (Claude Code)" "$("${AGENTIC_USER_BIN_DIR}/claude" --version)" "claude-code adapter passes AGENTIC_TARGET_VERSION to installer"

if AGENTIC_TARGET_VERSION="0.0.1" "${AGENTIC_LIB_DIR}/orchestrators/antigravity/adapter.sh" install >/dev/null 2>&1; then
  fail "antigravity adapter must fail closed on uncached AGENTIC_TARGET_VERSION"
else
  pass "antigravity adapter fails closed on uncached AGENTIC_TARGET_VERSION"
fi
mkdir -p "${AGENTIC_USER_DATA_DIR}/antigravity/1.4.2"
printf '#!/usr/bin/env bash\necho "agy 1.4.2"\n' >"${AGENTIC_USER_DATA_DIR}/antigravity/1.4.2/agy"
chmod +x "${AGENTIC_USER_DATA_DIR}/antigravity/1.4.2/agy"
AGENTIC_TARGET_VERSION="1.4.2" "${AGENTIC_LIB_DIR}/orchestrators/antigravity/adapter.sh" install >/dev/null
assert_eq "agy 1.4.2" "$("${AGENTIC_USER_BIN_DIR}/agy" --version)" "antigravity adapter restores cached version on rollback"

finish_suite
