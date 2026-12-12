#!/usr/bin/env bash
set -euo pipefail

export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config
load_schedule_config

SCHEDULE_FILE="${AGENTIC_ETC_DIR}/schedule.env"
HOLD_FILE="${AGENTIC_STATE_DIR}/shutdown.hold"
SYSTEMD_DIR="${AGENTIC_SYSTEMD_DIR:-/etc/systemd/system}"

usage() { printf '%s\n' 'Usage: agentic-schedule <apply|configure|enable|disable|hold|clear-hold|dry-run|shutdown-now|status> [args]'; }

write_schedule_env() {
  mkdir -p "$AGENTIC_ETC_DIR"
  printf 'SCHEDULE_ENABLED=%s\nSTART_TIME=%s\nSTOP_TIME=%s\nSCHEDULE_TIMEZONE=%s\nSCHEDULE_DAYS=%s\nGRACEFUL_SHUTDOWN_ENABLED=%s\nALLOW_BEST_EFFORT_NO_DRAIN=%s\nSHUTDOWN_RETRY_MINUTES=%s\nSHUTDOWN_IDLE_MINUTES=%s\n' \
    "$SCHEDULE_ENABLED" "$START_TIME" "$STOP_TIME" "$SCHEDULE_TIMEZONE" "$SCHEDULE_DAYS" "$GRACEFUL_SHUTDOWN_ENABLED" "$ALLOW_BEST_EFFORT_NO_DRAIN" "$SHUTDOWN_RETRY_MINUTES" "$SHUTDOWN_IDLE_MINUTES" >"$SCHEDULE_FILE"
  chmod 0644 "$SCHEDULE_FILE"
}

validate_time() { [[ "$1" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { log_err "Invalid time '$1'."; return 1; }; }
validate_int() { [[ "$2" =~ ^[0-9]+$ && "$2" -ge 1 && "$2" -le "$3" ]] || { log_err "Invalid $1 '$2' (1..$3)."; return 1; }; }

install_systemd_units() {
  mkdir -p "$SYSTEMD_DIR"
  printf '[Unit]\nDescription=Start agentic orchestrator\nAfter=network-online.target tailscaled.service\nWants=network-online.target\n[Service]\nType=oneshot\nRemainAfterExit=yes\nUser=%s\nExecStart=/usr/local/bin/agentic-ctl orchestrator start\nExecStop=/usr/local/bin/agentic-ctl orchestrator stop\n[Install]\nWantedBy=multi-user.target\n' "$AGENTIC_DEV_USER" >"${SYSTEMD_DIR}/agentic-orchestrator.service"
  printf '[Unit]\nDescription=Activity-aware shutdown guard\nAfter=network-online.target\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/agentic-shutdown-guard\n' >"${SYSTEMD_DIR}/agentic-shutdown-guard.service"
  printf '[Unit]\nDescription=Periodic shutdown guard timer\n[Timer]\nOnBootSec=5min\nOnUnitActiveSec=%smin\nAccuracySec=15s\nPersistent=false\n[Install]\nWantedBy=timers.target\n' "$SHUTDOWN_RETRY_MINUTES" >"${SYSTEMD_DIR}/agentic-shutdown-guard.timer"
  if [[ "${AGENTIC_SKIP_SYSTEMCTL:-0}" != "1" ]] && command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload
    systemctl enable agentic-orchestrator.service
    if [[ "$GRACEFUL_SHUTDOWN_ENABLED" == "true" ]]; then systemctl enable --now agentic-shutdown-guard.timer
    else systemctl disable --now agentic-shutdown-guard.timer >/dev/null 2>&1 || true; fi
  fi
  log_info "Schedule applied (graceful=${GRACEFUL_SHUTDOWN_ENABLED}, retry=${SHUTDOWN_RETRY_MINUTES}m, idle=${SHUTDOWN_IDLE_MINUTES}m)."
}

cmd_configure() {
  require_user "root"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --start) validate_time "$2"; START_TIME="$2"; shift 2 ;;
      --stop) validate_time "$2"; STOP_TIME="$2"; shift 2 ;;
      --timezone)
        if [[ ! "$2" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || [[ "$2" == *".."* ]] ||
           { [[ -d /usr/share/zoneinfo ]] && [[ ! -f "/usr/share/zoneinfo/$2" ]]; }; then
          log_err "Invalid TZ '$2'."; return 1
        fi
        SCHEDULE_TIMEZONE="$2"; shift 2 ;;
      --days) [[ "$2" =~ ^(MON|TUE|WED|THU|FRI|SAT|SUN)(,(MON|TUE|WED|THU|FRI|SAT|SUN))*$ ]] || { log_err "Invalid days '$2'."; return 1; }; SCHEDULE_DAYS="$2"; shift 2 ;;
      --retry-minutes) validate_int retry-minutes "$2" 60; SHUTDOWN_RETRY_MINUTES="$2"; shift 2 ;;
      --idle-minutes) validate_int idle-minutes "$2" 240; SHUTDOWN_IDLE_MINUTES="$2"; shift 2 ;;
      --graceful-shutdown) [[ "$2" == "true" || "$2" == "false" ]] || { log_err "Use true|false."; return 1; }; GRACEFUL_SHUTDOWN_ENABLED="$2"; shift 2 ;;
      --allow-best-effort-no-drain) [[ "$2" == "true" || "$2" == "false" ]] || { log_err "Use true|false."; return 1; }; ALLOW_BEST_EFFORT_NO_DRAIN="$2"; shift 2 ;;
      *) log_err "Unknown option: '$1'"; return 1 ;;
    esac
  done
  [[ "$START_TIME" != "$STOP_TIME" ]] || { log_err "START_TIME and STOP_TIME must differ."; return 1; }
  write_schedule_env
  install_systemd_units
}

cmd_hold() {
  require_user "root"
  local arg="${1:?Minutes or indefinite required}" now_epoch
  mkdir -p "$AGENTIC_STATE_DIR"
  if [[ "$arg" == "indefinite" ]]; then
    printf 'indefinite\n' >"$HOLD_FILE"
  elif [[ "$arg" =~ ^[0-9]+$ && "$arg" -gt 0 ]]; then
    now_epoch="${AGENTIC_MOCK_NOW_EPOCH:-$(date -u +%s)}"
    printf '%s\n' $((now_epoch + arg * 60)) >"$HOLD_FILE"
  else
    log_err "Specify positive minutes or 'indefinite'."; return 1
  fi
  log_info "Shutdown hold updated (${arg})."
}

cmd_shutdown_now() {
  require_user "root"
  local reason="explicit operator manual override" adapter ts log_file cmd
  while [[ $# -gt 0 ]]; do
    case "$1" in --reason) reason="$2"; shift 2 ;; *) log_err "Unknown option '$1'"; return 1 ;; esac
  done
  if adapter="$(orchestrator_adapter_path "$ORCHESTRATOR" 2>/dev/null)"; then
    if [[ "$(id -u)" -eq 0 && "${AGENTIC_SKIP_USER_SWITCH:-0}" != "1" ]] && id "$AGENTIC_DEV_USER" >/dev/null 2>&1; then
      runuser -u "$AGENTIC_DEV_USER" -- env -u HOME -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS AGENTIC_LIB_DIR="$AGENTIC_LIB_DIR" AGENTIC_ETC_DIR="$AGENTIC_ETC_DIR" "$adapter" stop || true
    else "$adapter" stop || true; fi
  fi
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  log_file="${AGENTIC_SHUTDOWN_LOG:-/var/log/agentic-shutdown.log}"
  reason="${reason//$'\n'/ }"; reason="${reason//$'\r'/ }"; reason="${reason//\"/\'}"
  mkdir -p "$(dirname "$log_file")" 2>/dev/null || true
  printf '%s decision=manual-shutdown orchestrator=%s reason="%s"\n' "$ts" "$ORCHESTRATOR" "$reason" | tee -a "$log_file" 2>/dev/null || true
  sync
  cmd="${AGENTIC_POWEROFF_CMD:-systemctl poweroff}"
  # shellcheck disable=SC2086
  $cmd
}

cmd_status() {
  printf 'Startup schedule:   %s (%s-%s %s, %s)\n' "$SCHEDULE_ENABLED" "$START_TIME" "$STOP_TIME" "$SCHEDULE_TIMEZONE" "$SCHEDULE_DAYS"
  printf 'Graceful shutdown:  %s (best_effort_no_drain=%s, retry=%sm, idle=%sm)\n' "$GRACEFUL_SHUTDOWN_ENABLED" "$ALLOW_BEST_EFFORT_NO_DRAIN" "$SHUTDOWN_RETRY_MINUTES" "$SHUTDOWN_IDLE_MINUTES"
  printf 'Orchestrator:       %s\n' "$ORCHESTRATOR"
  printf 'Shutdown hold:      %s\n' "$(cat "$HOLD_FILE" 2>/dev/null || echo none)"
  if [[ "${AGENTIC_SKIP_SYSTEMCTL:-0}" != "1" ]] && command -v systemctl >/dev/null 2>&1; then
    printf 'Timer active:       %s\n' "$(systemctl is-active agentic-shutdown-guard.timer 2>/dev/null || echo inactive)"
  fi
}

case "${1:-status}" in
  apply) require_user "root"; install_systemd_units ;;
  configure) shift; cmd_configure "$@" ;;
  enable) require_user "root"; GRACEFUL_SHUTDOWN_ENABLED="true"; write_schedule_env; install_systemd_units ;;
  disable) require_user "root"; GRACEFUL_SHUTDOWN_ENABLED="false"; write_schedule_env; install_systemd_units ;;
  hold) shift; cmd_hold "$@" ;;
  clear-hold) require_user "root"; rm -f "$HOLD_FILE"; log_info "Shutdown hold cleared." ;;
  dry-run) shift; "${AGENTIC_LIB_DIR}/scheduling/shutdown-guard.sh" --dry-run "$@" ;;
  shutdown-now) shift; cmd_shutdown_now "$@" ;;
  status) cmd_status ;;
  -h | --help) usage ;;
  *) log_err "Unknown command: '$1'"; usage; exit 1 ;;
esac
