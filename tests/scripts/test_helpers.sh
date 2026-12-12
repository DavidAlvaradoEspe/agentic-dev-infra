#!/usr/bin/env bash
set -euo pipefail

# Lightweight test helper library for unit and behavioral verification.
TESTS_PASSED=0
TESTS_FAILED=0

pass() {
  TESTS_PASSED=$((TESTS_PASSED + 1))
  printf '  [PASS] %s\n' "$1"
}

fail() {
  TESTS_FAILED=$((TESTS_FAILED + 1))
  printf '  [FAIL] %s\n' "$1" >&2
}

assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [[ "$expected" == "$actual" ]]; then pass "$msg"
  else fail "${msg} (expected='${expected}', actual='${actual}')"; fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$msg"
  else fail "${msg} (missing '${needle}' in '${haystack}')"; fi
}

assert_file_exists() {
  local path="$1" msg="$2"
  if [[ -e "$path" ]]; then pass "$msg"
  else fail "${msg} (missing path: ${path})"; fi
}

assert_file_missing() {
  local path="$1" msg="$2"
  if [[ ! -e "$path" ]]; then pass "$msg"
  else fail "${msg} (unexpected path exists: ${path})"; fi
}

setup_sandbox() {
  SANDBOX="$(mktemp -d)"
  export HOME="${SANDBOX}/home"
  export AGENTIC_LIB_DIR="${SANDBOX}/lib"
  export AGENTIC_ETC_DIR="${SANDBOX}/etc"
  export AGENTIC_STATE_DIR="${SANDBOX}/state"
  export AGENTIC_USER_CONFIG_DIR="${HOME}/.config/agentic"
  export AGENTIC_USER_DATA_DIR="${HOME}/.local/share/agentic"
  export AGENTIC_USER_BIN_DIR="${HOME}/.local/bin"
  export AGENTIC_SYSTEM_BIN_DIR="${SANDBOX}/sysbin"
  export AGENTIC_SYSTEMD_DIR="${SANDBOX}/systemd"
  export AGENTIC_WORKSPACE_DIR="${HOME}/workspace"
  export AGENTIC_SHUTDOWN_LOG="${SANDBOX}/shutdown.log"
  export AGENTIC_NPM_PREFIX="${HOME}/.local"
  export AGENTIC_SKIP_USER_CHECK=1
  export AGENTIC_SKIP_ARCH_CHECK=1
  export AGENTIC_SKIP_USER_SWITCH=1
  export AGENTIC_SKIP_SYSTEMCTL=1
  export AGENTIC_SKIP_PID_CHECK=1
  export AGENTIC_DISABLE_SYSLOG=1
  export AGENTIC_MOCK_CODERABBIT_REVIEWS=0
  export AGENTIC_MOCK_RPC_PROCS=0

  mkdir -p "$HOME" "$AGENTIC_LIB_DIR" "$AGENTIC_ETC_DIR" "$AGENTIC_STATE_DIR" \
    "$AGENTIC_USER_CONFIG_DIR" "$AGENTIC_USER_DATA_DIR" "$AGENTIC_USER_BIN_DIR" \
    "$AGENTIC_SYSTEM_BIN_DIR" "$AGENTIC_SYSTEMD_DIR" "${AGENTIC_WORKSPACE_DIR}/repos" \
    "${AGENTIC_WORKSPACE_DIR}/worktrees" "${SANDBOX}/mockbin"

  cp -R "${REPO_ROOT}/scripts/." "$AGENTIC_LIB_DIR/"
  chmod +x "${AGENTIC_LIB_DIR}/agentic-ctl" \
    "${AGENTIC_LIB_DIR}"/components/*.sh \
    "${AGENTIC_LIB_DIR}"/orchestrators/gentle-shell/adapter.sh \
    "${AGENTIC_LIB_DIR}"/scheduling/*.sh

  export PATH="${AGENTIC_USER_BIN_DIR}:${AGENTIC_SYSTEM_BIN_DIR}:${SANDBOX}/mockbin:${PATH}"
}

teardown_sandbox() {
  [[ -n "${SANDBOX:-}" && -d "${SANDBOX}" ]] && rm -rf -- "$SANDBOX"
}

# Create a configurable mock orchestrator adapter for deterministic shutdown-guard and switching tests.
create_mock_adapter() {
  local name="$1"
  local dir="${AGENTIC_LIB_DIR}/orchestrators/${name}"
  mkdir -p "$dir" "${AGENTIC_STATE_DIR}/mock-${name}"
  cat >"${dir}/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
STATE_DIR="${AGENTIC_STATE_DIR}/mock-${MOCK_ADAPTER_NAME:-mock}"
mkdir -p "$STATE_DIR"
case "${1:-}" in
  metadata) printf '{"schema":"agentic.orchestrator-metadata/v1","name":"%s","safe_for_auto_shutdown":true,"admission_control_supported":true}\n' "${MOCK_ADAPTER_NAME:-mock}" ;;
  install | update) printf 'installed:%s\n' "${AGENTIC_TARGET_VERSION:-1.0.0}" >>"${STATE_DIR}/calls.log" ;;
  uninstall) printf 'uninstalled\n' >>"${STATE_DIR}/calls.log" ;;
  configure) printf 'configured\n' >>"${STATE_DIR}/calls.log" ;;
  start) printf 'started\n' >>"${STATE_DIR}/calls.log" ;;
  stop) printf 'stopped\n' >>"${STATE_DIR}/calls.log" ;;
  health) [[ ! -f "${STATE_DIR}/unhealthy" ]] ;;
  activity)
    if [[ -f "${STATE_DIR}/activity_after_drain.json" && -f "${STATE_DIR}/drained" ]]; then
      cat "${STATE_DIR}/activity_after_drain.json"
    elif [[ -f "${STATE_DIR}/activity.json" ]]; then
      cat "${STATE_DIR}/activity.json"
    else
      exit 1
    fi
    ;;
  drain)
    if [[ -f "${STATE_DIR}/drain_fail" ]]; then exit 2; fi
    touch "${STATE_DIR}/drained"
    printf 'drained\n' >>"${STATE_DIR}/calls.log"
    ;;
  resume)
    rm -f "${STATE_DIR}/drained"
    printf 'resumed\n' >>"${STATE_DIR}/calls.log"
    ;;
  *) exit 1 ;;
esac
EOF
  sed -i "s/\${MOCK_ADAPTER_NAME:-mock}/${name}/g" "${dir}/adapter.sh"
  chmod +x "${dir}/adapter.sh"
}

finish_suite() {
  printf 'Summary: %d passed, %d failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
  [[ "$TESTS_FAILED" -eq 0 ]]
}
