#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/scripts/test_helpers.sh
source "${REPO_ROOT}/tests/scripts/test_helpers.sh"

printf '=== Suite: Activity-Aware Shutdown Guard, Scheduling & Overrides ===\n'
setup_sandbox
trap teardown_sandbox EXIT

# Mock poweroff command records invocations instead of shutting down the test host.
POWEROFF_MARKER="${SANDBOX}/poweroff.called"
export AGENTIC_POWEROFF_CMD="touch ${POWEROFF_MARKER}"

create_mock_adapter "safe-orch"
printf 'ORCHESTRATOR=safe-orch\n' >"${AGENTIC_ETC_DIR}/orchestrator.env"
cat >"${AGENTIC_ETC_DIR}/schedule.env" <<'EOF'
SCHEDULE_ENABLED=true
START_TIME=09:00
STOP_TIME=00:00
SCHEDULE_TIMEZONE=America/Guayaquil
SCHEDULE_DAYS=MON,TUE,WED,THU,FRI,SAT,SUN
GRACEFUL_SHUTDOWN_ENABLED=true
SHUTDOWN_RETRY_MINUTES=5
SHUTDOWN_IDLE_MINUTES=10
EOF

ACT_FILE="${AGENTIC_STATE_DIR}/mock-safe-orch/activity.json"
GUARD="${AGENTIC_LIB_DIR}/scheduling/shutdown-guard.sh"
SCHED="${AGENTIC_LIB_DIR}/scheduling/schedule-ctl.sh"

# Helper: write normalized activity JSON at given epoch.
write_activity() {
  local epoch="$1" status="$2" sess="${3:-0}" sub="${4:-0}" bg="${5:-0}" queue="${6:-0}" appr="${7:-0}" rev="${8:-0}" safe="${9:-true}" adm="${10:-true}"
  local iso
  iso="$(date -u -d "@${epoch}" +%Y-%m-%dT%H:%M:%SZ)"
  cat >"$ACT_FILE" <<EOF
{"schema":"agentic.activity/v1","orchestrator":"safe-orch","timestamp":"${iso}","status":"${status}","active_sessions":${sess},"subagents":${sub},"background_jobs":${bg},"queued_tasks":${queue},"pending_approvals":${appr},"active_reviews":${rev},"safe_for_auto_shutdown":${safe},"admission_control_supported":${adm},"reasons":[]}
EOF
}

# Base timestamp: 2026-12-12 00:05 America/Guayaquil (UTC-5 => 05:05:00Z). Inside shutdown window [00:00, 09:00).
T0="$(date -u -d '2026-12-12T05:05:00Z' +%s)"

# 1. Active sessions, subagents, background jobs, queued tasks, pending approvals, active reviews MUST postpone shutdown.
for case_def in \
  "active_session:active:1:0:0:0:0:0" \
  "active_subagent:active:0:1:0:0:0:0" \
  "background_job:active:0:0:1:0:0:0" \
  "queued_task:active:0:0:0:1:0:0" \
  "pending_approval:active:0:0:0:0:1:0" \
  "active_review:active:0:0:0:0:0:1"; do
  IFS=':' read -r label st s sb bg q ap rv <<<"$case_def"
  write_activity "$T0" "$st" "$s" "$sb" "$bg" "$q" "$ap" "$rv"
  out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" "$GUARD")"
  assert_contains "$out" "decision=postpone" "Postpones shutdown on ${label}"
  assert_file_missing "$POWEROFF_MARKER" "No poweroff on ${label}"
done

# 2. Host-level active CodeRabbit review postpones even if adapter reports idle.
write_activity "$T0" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" AGENTIC_MOCK_CODERABBIT_REVIEWS=1 "$GUARD")"
assert_contains "$out" "decision=postpone" "Postpones shutdown when host CodeRabbit review is active"

# 3. Fail-closed on malformed JSON, stale timestamp, missing activity, or unsafe adapter (e.g. gentle-shell).
printf '{not-json' >"$ACT_FILE"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" "$GUARD")"
assert_contains "$out" "decision=postpone" "Fails closed on malformed activity JSON"

write_activity "$((T0 - 120))" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" "$GUARD")"
assert_contains "$out" "decision=postpone" "Fails closed on stale activity report"

rm -f "$ACT_FILE"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" "$GUARD")"
assert_contains "$out" "decision=postpone" "Fails closed when activity probe fails/missing"

write_activity "$T0" "idle" 0 0 0 0 0 0 false false
out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" "$GUARD")"
assert_contains "$out" "decision=postpone" "Fails closed when adapter reports safe_for_auto_shutdown=false"

# 4. Consecutive idle tracking across 5-minute retries -> requires 10 full consecutive idle minutes!
T1="$T0"
write_activity "$T1" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T1" "$GUARD")"
assert_contains "$out" "decision=wait" "First idle sample starts consecutive idle timer (0/10m)"

T2="$((T0 + 300))" # +5m
write_activity "$T2" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T2" "$GUARD")"
assert_contains "$out" "decision=wait" "Second idle sample at +5m still waits (5/10m)"
assert_file_missing "$POWEROFF_MARKER" "No poweroff at 5m idle"

# 5. Shutdown race condition: new task arrives AFTER drain -> abort & resume!
T3="$((T0 + 600))" # +10m
write_activity "$T3" "idle"
cat >"${AGENTIC_STATE_DIR}/mock-safe-orch/activity_after_drain.json" <<EOF
{"schema":"agentic.activity/v1","orchestrator":"safe-orch","timestamp":"$(date -u -d "@${T3}" +%Y-%m-%dT%H:%M:%SZ)","status":"active","active_sessions":1,"subagents":0,"background_jobs":0,"queued_tasks":0,"pending_approvals":0,"active_reviews":0,"safe_for_auto_shutdown":true,"admission_control_supported":true,"reasons":["race-task"]}
EOF
out="$(AGENTIC_MOCK_NOW_EPOCH="$T3" "$GUARD")"
assert_contains "$out" "race-condition abort" "Race condition after drain aborts shutdown"
assert_file_missing "$POWEROFF_MARKER" "No poweroff after race-condition abort"
assert_contains "$(cat "${AGENTIC_STATE_DIR}/mock-safe-orch/calls.log")" "resumed" "Adapter resume called after race abort"
rm -f "${AGENTIC_STATE_DIR}/mock-safe-orch/activity_after_drain.json"

# 6. Drain unsupported/fails -> fails closed and resets idle streak.
write_activity "$T1" "idle"
AGENTIC_MOCK_NOW_EPOCH="$T1" "$GUARD" >/dev/null
touch "${AGENTIC_STATE_DIR}/mock-safe-orch/drain_fail"
write_activity "$T3" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T3" "$GUARD")"
assert_contains "$out" "decision=postpone" "Drain failure fails closed"
assert_file_missing "$POWEROFF_MARKER" "No poweroff when drain fails"
rm -f "${AGENTIC_STATE_DIR}/mock-safe-orch/drain_fail"

# 7. Scheduling boundary: entering 09:00 operating window cancels pending shutdown retries!
write_activity "$T1" "idle"
AGENTIC_MOCK_NOW_EPOCH="$T1" "$GUARD" >/dev/null
assert_file_exists "${AGENTIC_STATE_DIR}/shutdown-idle-since" "Idle timer file recorded during shutdown window"
T_OPERATING="$(date -u -d '2026-12-12T14:00:00Z' +%s)" # 09:00 America/Guayaquil
out="$(AGENTIC_MOCK_NOW_EPOCH="$T_OPERATING" "$GUARD")"
assert_contains "$out" "decision=cancel" "Operating window start cancels pending shutdown retries"
assert_file_missing "${AGENTIC_STATE_DIR}/shutdown-idle-since" "Idle streak cleared when operating window begins"

# 8. Temporary hold override postpones shutdown cleanly.
AGENTIC_MOCK_NOW_EPOCH="$T0" "$SCHED" hold 30 >/dev/null
write_activity "$T0" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T0" "$GUARD")"
assert_contains "$out" "decision=postpone" "Temporary hold postpones shutdown"
"$SCHED" clear-hold >/dev/null

# 9. Clean consecutive 10m idle with drain succeeds and triggers poweroff (stop).
write_activity "$T1" "idle"
AGENTIC_MOCK_NOW_EPOCH="$T1" "$GUARD" >/dev/null
write_activity "$T3" "idle"
out="$(AGENTIC_MOCK_NOW_EPOCH="$T3" "$GUARD")"
assert_contains "$out" "decision=shutdown" "Verified 10m consecutive idle + drain initiates clean shutdown"
assert_file_exists "$POWEROFF_MARKER" "Poweroff command invoked once all safety checks pass"
rm -f "$POWEROFF_MARKER"

# 10. Explicit manual operator override triggers clean stop even if graceful shutdown is disabled.
"$SCHED" disable >/dev/null
"$SCHED" shutdown-now --reason "maintenance test" >/dev/null
assert_file_exists "$POWEROFF_MARKER" "Manual override stops EC2 intentionally"
assert_contains "$(cat "$AGENTIC_SHUTDOWN_LOG")" "decision=manual-shutdown" "Manual shutdown logged with reason"

# 11. Dry-run must never create or clear the real shutdown-idle-since marker.
rm -f "${AGENTIC_STATE_DIR}/shutdown-idle-since" "${AGENTIC_STATE_DIR}/shutdown-idle-since.dry-run"
write_activity "$T1" "idle"
AGENTIC_MOCK_NOW_EPOCH="$T1" "$GUARD" --dry-run >/dev/null
assert_file_missing "${AGENTIC_STATE_DIR}/shutdown-idle-since" "Dry-run does not create real shutdown-idle-since marker"

# 12. Invalid zoneinfo timezone rejected by schedule-ctl configure.
if [[ -d /usr/share/zoneinfo ]]; then
  if "$SCHED" configure --timezone Foo/Bar >/dev/null 2>&1; then
    fail "Invalid zoneinfo timezone Foo/Bar must be rejected"
  else
    pass "Invalid zoneinfo timezone Foo/Bar rejected"
  fi
fi

# 13. Explicit root opt-in ALLOW_BEST_EFFORT_NO_DRAIN=true allows 21:00 activity-aware stop
# without drain while still postponing on active workloads and requiring 10m idle.
"$SCHED" configure --stop 21:00 --graceful-shutdown true --allow-best-effort-no-drain true >/dev/null
touch "${AGENTIC_STATE_DIR}/mock-safe-orch/drain_fail"
rm -f "$POWEROFF_MARKER" "${AGENTIC_STATE_DIR}/shutdown-idle-since"
T_9PM="$(date -u -d '2026-12-13T02:05:00Z' +%s)" # 21:05 America/Guayaquil
write_activity "$T_9PM" "active" 1 0 0 0 0 0 false false
out="$(AGENTIC_MOCK_NOW_EPOCH="$T_9PM" "$GUARD")"
assert_contains "$out" "decision=postpone" "Best-effort mode still postpones when session is active"
write_activity "$T_9PM" "idle" 0 0 0 0 0 0 false false
out="$(AGENTIC_MOCK_NOW_EPOCH="$T_9PM" "$GUARD")"
assert_contains "$out" "decision=wait" "Best-effort mode starts 10m idle timer at 21:05"
T_9PM_10="$((T_9PM + 600))"
write_activity "$T_9PM_10" "idle" 0 0 0 0 0 0 false false
out="$(AGENTIC_MOCK_NOW_EPOCH="$T_9PM_10" "$GUARD")"
assert_contains "$out" "decision=shutdown" "Best-effort mode stops EC2 after 10m consecutive idle"
assert_file_exists "$POWEROFF_MARKER" "Best-effort mode triggers poweroff cleanly"

finish_suite
