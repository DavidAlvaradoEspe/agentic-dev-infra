#!/usr/bin/env bash
set -euo pipefail

export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config
load_schedule_config

DRY_RUN="false"; IGNORE_WINDOW="false"
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN="true" ;;
    --ignore-window) IGNORE_WINDOW="true" ;;
    *) log_err "Unknown arg: '${arg}'"; exit 1 ;;
  esac
done

IDLE_FILE="${AGENTIC_STATE_DIR}/shutdown-idle-since"
[[ "$DRY_RUN" == "true" ]] && IDLE_FILE="${AGENTIC_STATE_DIR}/shutdown-idle-since.dry-run"
HOLD_FILE="${AGENTIC_STATE_DIR}/shutdown.hold"
LOG_FILE="${AGENTIC_SHUTDOWN_LOG:-/var/log/agentic-shutdown.log}"
ACTIVITY_MAX_AGE_SECS="${AGENTIC_ACTIVITY_MAX_AGE_SECS:-30}"
POWEROFF_CMD="${AGENTIC_POWEROFF_CMD:-systemctl poweroff}"
NOW_EPOCH="${AGENTIC_MOCK_NOW_EPOCH:-$(date -u +%s)}"

log_decision() {
  local ts msg clean_reason
  clean_reason="${2//$'\n'/ }"; clean_reason="${clean_reason//$'\r'/ }"; clean_reason="${clean_reason//\"/\'}"
  ts="$(date -u -d "@${NOW_EPOCH}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)"
  msg="${ts} decision=$1 orchestrator=${ORCHESTRATOR} reason=\"${clean_reason}\""
  printf '%s\n' "$msg"
  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null && printf '%s\n' "$msg" >>"$LOG_FILE" 2>/dev/null || true
  if command -v logger >/dev/null 2>&1 && [[ "${AGENTIC_DISABLE_SYSLOG:-0}" != "1" ]]; then
    logger -t agentic-shutdown-guard "$msg" || true
  fi
}

clear_idle() { [[ "$DRY_RUN" == "true" ]] || rm -f "$IDLE_FILE"; }
t2m() { printf '%d\n' $((10#${1%%:*} * 60 + 10#${1##*:})); }
day_on() { [[ ",${SCHEDULE_DAYS}," == *",$1,"* ]]; }

in_shutdown_window() {
  local sm em nm td pd
  sm="$(t2m "$START_TIME")"; em="$(t2m "$STOP_TIME")"
  nm="$(t2m "$(LC_ALL=C TZ="$SCHEDULE_TIMEZONE" date -d "@${NOW_EPOCH}" +%H:%M)")"
  td="$(LC_ALL=C TZ="$SCHEDULE_TIMEZONE" date -d "@${NOW_EPOCH}" +%a | tr '[:lower:]' '[:upper:]')"
  pd="$(LC_ALL=C TZ="$SCHEDULE_TIMEZONE" date -d "@$((NOW_EPOCH - 86400))" +%a | tr '[:lower:]' '[:upper:]')"
  if [[ "$em" -lt "$sm" ]]; then
    [[ "$nm" -ge "$em" && "$nm" -lt "$sm" ]] && day_on "$pd" && return 0
    return 1
  fi
  if [[ "$nm" -ge "$em" ]]; then day_on "$td" && return 0
  elif [[ "$nm" -lt "$sm" ]]; then day_on "$pd" && return 0; fi
  return 1
}

check_hold() {
  [[ -r "$HOLD_FILE" ]] || return 1
  local raw; raw="$(tr -d '[:space:]' <"$HOLD_FILE")"
  [[ "$raw" == "indefinite" ]] && { log_decision postpone "temporary hold active (indefinite)"; return 0; }
  if [[ "$raw" =~ ^[0-9]+$ ]]; then
    if [[ "$NOW_EPOCH" -lt "$raw" ]]; then
      log_decision postpone "temporary hold active ($(((raw - NOW_EPOCH + 59) / 60))m remaining)"; return 0
    fi
    rm -f "$HOLD_FILE"; return 1
  fi
  log_decision postpone "malformed hold file (fail-closed)"; return 0
}

query_adapter() {
  if [[ "$(id -u)" -eq 0 && "${AGENTIC_SKIP_USER_SWITCH:-0}" != "1" ]] && id "$AGENTIC_DEV_USER" >/dev/null 2>&1; then
    runuser -u "$AGENTIC_DEV_USER" -- env AGENTIC_LIB_DIR="$AGENTIC_LIB_DIR" AGENTIC_ETC_DIR="$AGENTIC_ETC_DIR" "$1" "$2"
  else "$1" "$2"; fi
}

evaluate_activity_json() {
  local json="$1" verdict ts_raw ts_ep age hr
  EVAL_REASON=""
  if [[ -z "$json" ]] || ! verdict="$(printf '%s' "$json" | jq -r '
    . as $r |
    def int_ge0(k): ($r[k] | type == "number" and . == floor and . >= 0);
    if .schema != "agentic.activity/v1" then "ERR\tunsupported schema " + (.schema // "" | tostring)
    elif (.timestamp // "") == "" then "ERR\tmissing timestamp"
    elif (.safe_for_auto_shutdown != true) or (.admission_control_supported != true) then
      "ERR\tadapter unsafe for auto-shutdown (safe=" + (.safe_for_auto_shutdown|tostring) + ", admission=" + (.admission_control_supported|tostring) + (if ((.reasons//[])|length)>0 then ": " + (.reasons|join("; ")) else "" end) + ")"
    elif ([ "active_sessions","subagents","background_jobs","queued_tasks","pending_approvals","active_reviews" ] | all(int_ge0(.))) | not then
      "ERR\tinvalid numeric activity field"
    elif (.active_sessions > 0) then "ERR\tactive_sessions=" + (.active_sessions|tostring)
    elif (.subagents > 0) then "ERR\tsubagents=" + (.subagents|tostring)
    elif (.background_jobs > 0) then "ERR\tbackground_jobs=" + (.background_jobs|tostring)
    elif (.queued_tasks > 0) then "ERR\tqueued_tasks=" + (.queued_tasks|tostring)
    elif (.pending_approvals > 0) then "ERR\tpending_approvals=" + (.pending_approvals|tostring)
    elif (.active_reviews > 0) then "ERR\tactive_reviews=" + (.active_reviews|tostring)
    elif .status != "idle" then "ERR\tstatus=" + (.status // "unknown" | tostring)
    else "OK\t" + .timestamp
    end' 2>/dev/null)"; then
    EVAL_REASON="missing or malformed activity JSON (fail-closed)"; return 1
  fi
  if [[ "$verdict" == ERR$'\t'* ]]; then
    EVAL_REASON="${verdict#ERR$'\t'} (fail-closed)"; return 1
  fi
  ts_raw="${verdict#OK$'\t'}"
  if ! ts_ep="$(date -u -d "$ts_raw" +%s 2>/dev/null)"; then
    EVAL_REASON="invalid timestamp '${ts_raw}' (fail-closed)"; return 1
  fi
  age=$((NOW_EPOCH - ts_ep))
  if [[ "$age" -gt "$ACTIVITY_MAX_AGE_SECS" || "$age" -lt -60 ]]; then
    EVAL_REASON="stale activity report (age=${age}s, fail-closed)"; return 1
  fi
  if hr="$(detect_active_coderabbit_reviews 2>/dev/null)"; then
    EVAL_REASON="active host CodeRabbit review(s): ${hr}"; return 1
  fi
}

mkdir -p "$AGENTIC_STATE_DIR"
acquire_lock "${AGENTIC_STATE_DIR}/shutdown-guard.lock"

if [[ "$IGNORE_WINDOW" != "true" ]] && ! in_shutdown_window; then
  if [[ -f "$IDLE_FILE" ]]; then
    clear_idle; log_decision cancel "operating window active (start=${START_TIME} ${SCHEDULE_TIMEZONE}); cleared pending shutdown retries"
  else
    log_decision skip "inside operating window (${START_TIME}-${STOP_TIME} ${SCHEDULE_TIMEZONE})"
  fi
  exit 0
fi

if check_hold; then clear_idle; exit 0; fi
if [[ "$GRACEFUL_SHUTDOWN_ENABLED" != "true" && "$DRY_RUN" != "true" ]]; then
  clear_idle; log_decision disabled "GRACEFUL_SHUTDOWN_ENABLED=false"; exit 0
fi

adapter="$(orchestrator_adapter_path "$ORCHESTRATOR" 2>/dev/null)" || { clear_idle; log_decision postpone "adapter '${ORCHESTRATOR}' unavailable (fail-closed)"; exit 0; }
activity_json="$(query_adapter "$adapter" activity 2>/dev/null)" || { clear_idle; log_decision postpone "adapter activity probe failed (fail-closed)"; exit 0; }
evaluate_activity_json "$activity_json" || { clear_idle; log_decision postpone "$EVAL_REASON"; exit 0; }

req_secs=$((SHUTDOWN_IDLE_MINUTES * 60))
idle_since=""; [[ -r "$IDLE_FILE" ]] && idle_since="$(tr -d '[:space:]' <"$IDLE_FILE")"
if [[ ! "$idle_since" =~ ^[0-9]+$ || "$idle_since" -gt "$NOW_EPOCH" ]]; then
  printf '%s\n' "$NOW_EPOCH" >"$IDLE_FILE"
  log_decision wait "idle started (0/${SHUTDOWN_IDLE_MINUTES}m, retry=${SHUTDOWN_RETRY_MINUTES}m)"; exit 0
fi
elapsed=$((NOW_EPOCH - idle_since))
if [[ "$elapsed" -lt "$req_secs" ]]; then
  log_decision wait "idle $((elapsed / 60))/${SHUTDOWN_IDLE_MINUTES}m; waiting"; exit 0
fi

query_adapter "$adapter" drain >/dev/null 2>&1 || { clear_idle; log_decision postpone "task admission control (drain) unsupported/failed (fail-closed)"; exit 0; }
if ! verify_json="$(query_adapter "$adapter" activity 2>/dev/null)" || ! evaluate_activity_json "$verify_json"; then
  query_adapter "$adapter" resume >/dev/null 2>&1 || true
  clear_idle; log_decision postpone "race-condition abort after drain: ${EVAL_REASON:-activity failed}"; exit 0
fi

if [[ "$DRY_RUN" == "true" ]]; then
  query_adapter "$adapter" resume >/dev/null 2>&1 || true
  log_decision dry-run-shutdown "idle $((elapsed / 60))m and drain verified; would stop EC2"; exit 0
fi

query_adapter "$adapter" stop >/dev/null 2>&1 || true
clear_idle
log_decision shutdown "idle $((elapsed / 60))m with drain active; stopping EC2"
sync
# shellcheck disable=SC2086
$POWEROFF_CMD
