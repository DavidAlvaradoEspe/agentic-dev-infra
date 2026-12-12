#!/usr/bin/env bash
set -euo pipefail
umask 077

export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

STATUS_MAX_AGE_SECS="${GENTLE_SHELL_STATUS_MAX_AGE_SECS:-30}"

active_agent_dir() {
  if [[ -n "${PI_CODING_AGENT_DIR:-}" ]]; then printf '%s\n' "$PI_CODING_AGENT_DIR"
  elif [[ "${GENTLE_SHELL_MODE:-standalone}" == "linked" ]]; then printf '%s/.pi/agent\n' "$HOME"
  else printf '%s/.gentle-shell/agent\n' "$HOME"; fi
}

cmd_metadata() {
  jq -n --arg v "${GENTLE_SHELL_VERSION:-}" --arg m "${GENTLE_SHELL_MODE:-standalone}" --arg d "$(active_agent_dir)" \
    '{schema:"agentic.orchestrator-metadata/v1",name:"gentle-shell",version_pin:$v,mode:$m,agent_dir:$d,activity_coverage:"partial",admission_control_supported:false,safe_for_auto_shutdown:false,state_dirs:[$d,"~/.gentle-shell","~/.pi"]}'
}

cmd_install_or_update() {
  require_user "$AGENTIC_DEV_USER"
  local ver="${AGENTIC_TARGET_VERSION:-$GENTLE_SHELL_VERSION}"
  npm_install_pinned "gentle-shell" "gentle-pi" "gentle-shell" "$ver"
  log_info "Gentle Shell ${ver} ready."
  if is_enabled "ENABLE_GENTLE_SHELL_SERVER"; then
    require_x86_64
    install_github_release_binary "gentle-shell-server" "Gentleman-Programming/gentle-shell-gpui" \
      "gentle-shell-server" "${GENTLE_SHELL_SERVER_VERSION:-latest}" "SHA256SUMS" \
      '(gentle-shell-server|gentle-shell-gpui).*linux.*(x86_64|amd64).*\.tar\.gz$' "${GENTLE_SHELL_SERVER_SHA256:-}"
  fi
}

cleanup_skill_links() {
  local dir="$1" e t
  for e in "${dir}"/*; do
    [[ -L "$e" ]] || continue
    t="$(readlink "$e" || true)"
    if [[ "$t" == "${AGENTIC_USER_DATA_DIR}/skills/coderabbitai/"* ]]; then
      rm -f "$e"
    fi
  done
  return 0
}

register_skills() {
  local dst s name linked=0
  dst="$(active_agent_dir)/skills"; mkdir -p "$dst"
  cleanup_skill_links "$dst"
  is_enabled "ENABLE_CODERABBIT_SKILLS" || return 0
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    name="$(basename "$s")"
    [[ -e "${dst}/${name}" && ! -L "${dst}/${name}" ]] && { log_warn "Skipping non-symlink skill '${name}'."; continue; }
    ln -sfn "$s" "${dst}/${name}"
    linked=$((linked + 1))
  done < <("${AGENTIC_LIB_DIR}/components/coderabbit-skills.sh" list)
  log_info "Registered ${linked} CodeRabbit skill(s) in ${dst}."
}

cmd_configure() {
  require_user "$AGENTIC_DEV_USER"
  export GENTLE_AI_TELEMETRY=0
  if command -v gentle-shell >/dev/null 2>&1; then
    if [[ "${GENTLE_SHELL_MODE:-standalone}" == "linked" ]]; then gentle-shell setup --link || gentle-shell setup
    else gentle-shell setup; fi
    gentle-shell remove npm:pi-web-access >/dev/null 2>&1 || true
  fi
  register_skills
  if is_enabled "ENABLE_GENTLE_SHELL_SERVER" && command -v gentle-shell-server >/dev/null 2>&1; then
    local d="${HOME}/.config/systemd/user/gentle-shell-server.service.d"
    mkdir -p "$d"
    printf '[Service]\nEnvironment="PATH=%s:/usr/local/bin:/usr/bin:/bin"\n' "$AGENTIC_USER_BIN_DIR" >"${d}/path.conf"
    ensure_user_systemd_env; systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
}

cmd_uninstall() {
  require_user "$AGENTIC_DEV_USER"
  cmd_stop || true
  cleanup_skill_links "$(active_agent_dir)/skills"
  rm -f "${AGENTIC_USER_BIN_DIR}/gentle-shell-server"
  npm_remove_pkg "gentle-pi"
  log_info "Uninstalled Gentle Shell; preserved user data."
}

cmd_start() {
  is_enabled "ENABLE_GENTLE_SHELL_SERVER" || return 0
  ensure_user_systemd_env
  if systemctl --user cat gentle-shell-server.service >/dev/null 2>&1; then
    systemctl --user start gentle-shell-server.service
  else
    log_warn "gentle-shell-server.service missing; run 'gentle-shell-server install --tailnet --web'."
  fi
}

cmd_stop() {
  is_enabled "ENABLE_GENTLE_SHELL_SERVER" || return 0
  ensure_user_systemd_env
  systemctl --user is-active --quiet gentle-shell-server.service 2>/dev/null && systemctl --user stop gentle-shell-server.service || true
}

cmd_health() {
  command -v gentle-shell >/dev/null 2>&1 && gentle-shell --version >/dev/null 2>&1 || return 1
  if is_enabled "ENABLE_CODERABBIT_SKILLS"; then
    [[ "$(find -L "$(active_agent_dir)/skills" -maxdepth 2 -type f -name 'SKILL.md' 2>/dev/null | wc -l | tr -d '[:space:]')" -gt 0 ]] || return 1
  fi
  if is_enabled "ENABLE_GENTLE_SHELL_SERVER"; then
    command -v gentle-shell-server >/dev/null 2>&1 && gentle-shell-server status >/dev/null 2>&1 || return 1
  fi
}

cmd_activity() {
  local now_epoch now_iso active_sessions=0 subagents=0 background_jobs=0 queued_tasks=0 pending_approvals=0 active_reviews=0
  local status="idle" reasons=() status_dirs=() seen="" dir file parsed schema state pid upd upd_ep age
  now_epoch="${AGENTIC_MOCK_NOW_EPOCH:-$(date -u +%s)}"
  now_iso="$(date -u -d "@${now_epoch}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ -n "${GENTLE_SHELL_STATUS_DIR:-}" ]]; then status_dirs=("$GENTLE_SHELL_STATUS_DIR")
  else status_dirs=("${HOME}/.gentle-shell/agent-status" "${HOME}/.pi/agent/agent-status" "$(active_agent_dir)/agent-status"); fi

  for dir in "${status_dirs[@]}"; do
    [[ -d "$dir" ]] || continue
    for file in "$dir"/*.json; do
      [[ -e "$file" && "$seen" != *"|${file}|"* ]] || continue
      seen="${seen}|${file}|"
      if ! parsed="$(jq -r '[(.schema // ""), (.state // ""), ((.pid // "")|tostring), ((.updatedAt // .updated_at // .timestamp // "")|tostring)] | @tsv' "$file" 2>/dev/null)"; then
        status="unknown"; reasons+=("malformed status file: $(basename "$file")"); continue
      fi
      IFS=$'\t' read -r schema state pid upd <<<"$parsed"
      if [[ "$schema" != "gentle-shell.agent-status/v1" ]]; then
        status="unknown"; reasons+=("bad schema '${schema}' in $(basename "$file")"); continue
      fi
      if [[ "$upd" =~ ^[0-9]+$ ]]; then upd_ep="$upd"
      elif [[ -z "$upd" ]] || ! upd_ep="$(date -u -d "$upd" +%s 2>/dev/null)"; then
        status="unknown"; reasons+=("bad timestamp in $(basename "$file")"); continue
      fi
      age=$((now_epoch - upd_ep))
      if [[ "$age" -gt "$STATUS_MAX_AGE_SECS" || "$age" -lt -60 ]]; then
        status="unknown"; reasons+=("stale status ($(basename "$file"), age=${age}s)"); continue
      fi
      if [[ ! "$pid" =~ ^[0-9]+$ ]] || { [[ "${AGENTIC_SKIP_PID_CHECK:-0}" != "1" ]] && ! kill -0 "$pid" 2>/dev/null; }; then
        status="unknown"; reasons+=("invalid/dead pid '${pid}' in $(basename "$file")"); continue
      fi
      case "$state" in
        working) active_sessions=$((active_sessions + 1)); reasons+=("session working (pid=${pid})") ;;
        blocked) pending_approvals=$((pending_approvals + 1)); reasons+=("session awaiting approval (pid=${pid})") ;;
        idle) ;;
        *) status="unknown"; reasons+=("unknown state '${state}' in $(basename "$file")") ;;
      esac
    done
  done

  if [[ -n "${AGENTIC_MOCK_RPC_PROCS:-}" ]]; then
    background_jobs=$((background_jobs + AGENTIC_MOCK_RPC_PROCS))
    [[ "$AGENTIC_MOCK_RPC_PROCS" -gt 0 ]] && reasons+=("rpc processes active (${AGENTIC_MOCK_RPC_PROCS})")
  elif is_enabled "ENABLE_GENTLE_SHELL_SERVER"; then
    local sj="" sc="" sa=0 sb=0 su=0
    if command -v gentle-shell-server >/dev/null 2>&1 && sj="$(gentle-shell-server list --json 2>/dev/null)" &&
       sc="$(printf '%s' "$sj" | jq -r 'if type!="array" then error else map(.state//""|ascii_downcase)|[(map(select(IN("working","running")))|length),(map(select(IN("blocked","needs_you","waiting")))|length),(map(select(IN("idle","working","running","blocked","needs_you","waiting")|not))|length)]|@tsv end' 2>/dev/null)"; then
      IFS=$'\t' read -r sa sb su <<<"$sc"
      [[ "$sa" -gt 0 ]] && { active_sessions=$((active_sessions + sa)); reasons+=("server working (${sa})"); }
      [[ "$sb" -gt 0 ]] && { pending_approvals=$((pending_approvals + sb)); reasons+=("server blocked (${sb})"); }
      [[ "$su" -gt 0 ]] && { status="unknown"; reasons+=("unknown server state (${su})"); }
    else status="unknown"; reasons+=("gentle-shell-server list failed"); fi
  elif command -v pgrep >/dev/null 2>&1; then
    local rpc_out="" rpc_rc=0 rpc_c=0
    rpc_out="$(pgrep -u "$AGENTIC_DEV_USER" -f 'gentle-shell.*--mode[[:space:]]+rpc' 2>/dev/null)" || rpc_rc=$?
    if [[ "$rpc_rc" -eq 0 && -n "$rpc_out" ]]; then
      rpc_c="$(printf '%s\n' "$rpc_out" | wc -l | tr -d '[:space:]')"
      background_jobs=$((background_jobs + rpc_c)); reasons+=("gentle-shell rpc processes (${rpc_c})")
    elif [[ "$rpc_rc" -gt 1 ]]; then
      status="unknown"; reasons+=("rpc process probe failed (pgrep exit ${rpc_rc})")
    fi
  fi

  local rc_c=0
  if rc_c="$(detect_active_coderabbit_reviews 2>/dev/null)"; then
    active_reviews="$rc_c"; reasons+=("active CodeRabbit review(s): ${rc_c}")
  fi
  if [[ "$status" != "unknown" && $((active_sessions + subagents + background_jobs + queued_tasks + pending_approvals + active_reviews)) -gt 0 ]]; then
    status="active"
  fi
  reasons+=("lacks authoritative RPC/subagent/queue API and drain")

  jq -n --arg ts "$now_iso" --arg st "$status" \
    --argjson as "$active_sessions" --argjson sa "$subagents" --argjson bg "$background_jobs" \
    --argjson qt "$queued_tasks" --argjson pa "$pending_approvals" --argjson ar "$active_reviews" \
    --argjson r "$(printf '%s\n' "${reasons[@]}" | jq -R . | jq -s .)" \
    '{schema:"agentic.activity/v1",orchestrator:"gentle-shell",timestamp:$ts,status:$st,active_sessions:$as,subagents:$sa,background_jobs:$bg,queued_tasks:$qt,pending_approvals:$pa,active_reviews:$ar,activity_coverage:"partial",admission_control_supported:false,safe_for_auto_shutdown:false,reasons:$r}'
}

case "${1:-}" in
  metadata) cmd_metadata ;;
  install | update) cmd_install_or_update ;;
  uninstall) cmd_uninstall ;;
  configure) cmd_configure ;;
  start) cmd_start ;;
  stop) cmd_stop ;;
  health) cmd_health ;;
  activity) cmd_activity ;;
  drain) log_warn "drain unsupported; failing closed."; exit 2 ;;
  resume) exit 0 ;;
  *) log_err "Unknown cmd '${1:-}'"; exit 1 ;;
esac
