#!/usr/bin/env bash

HOME="${HOME:-$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6 || true)}"
HOME="${HOME:-/root}"
export HOME

AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
AGENTIC_ETC_DIR="${AGENTIC_ETC_DIR:-/etc/agentic}"
AGENTIC_STATE_DIR="${AGENTIC_STATE_DIR:-/var/lib/agentic}"
AGENTIC_USER_CONFIG_DIR="${AGENTIC_USER_CONFIG_DIR:-${HOME}/.config/agentic}"
AGENTIC_USER_DATA_DIR="${AGENTIC_USER_DATA_DIR:-${HOME}/.local/share/agentic}"
AGENTIC_USER_BIN_DIR="${AGENTIC_USER_BIN_DIR:-${HOME}/.local/bin}"
AGENTIC_WORKSPACE_DIR="${AGENTIC_WORKSPACE_DIR:-${HOME}/workspace}"
AGENTIC_DEV_USER="${AGENTIC_DEV_USER:-developer}"

log_info() { printf '[agentic] %s\n' "$*"; }
log_warn() { printf '[agentic] WARN: %s\n' "$*" >&2; }
log_err() { printf '[agentic] ERROR: %s\n' "$*" >&2; }

load_env_file() {
  local file="$1" allow_re="${2:-^[A-Z][A-Z0-9_]*$}" line key val
  [[ -r "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^[[:space:]]*([A-Z][A-Z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
      [[ "$key" =~ $allow_re ]] || continue
      if [[ "$val" =~ ^\"(.*)\"$ ]]; then val="${BASH_REMATCH[1]}"
      elif [[ "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
      printf -v "$key" '%s' "$val"; export "${key?}"
    fi
  done <"$file"
}

load_agentic_config() {
  local base_vk='NODE_VERSION|NODE_SHA256|PI_VERSION|GENTLE_SHELL_VERSION|GENTLE_SHELL_MODE|GENTLE_SHELL_SERVER_VERSION|GENTLE_SHELL_SERVER_SHA256|ENGRAM_VERSION|ENGRAM_SHA256|CODEX_VERSION|CODERABBIT_SKILLS_REPO|CODERABBIT_SKILLS_REF|ENABLE_[A-Z0-9_]+'
  local sys_vk="^(${base_vk}|CODERABBIT_CLI_VERSION|CODERABBIT_CLI_INSTALL_DIR|CODERABBIT_INSTALLER_SHA256)$"
  local usr_vk="^(${base_vk})$"
  local f
  for f in "${AGENTIC_LIB_DIR}/versions.env" "${AGENTIC_ETC_DIR}/versions.env" "${AGENTIC_ETC_DIR}/components.env"; do
    load_env_file "$f" "$sys_vk"
  done
  load_env_file "${AGENTIC_ETC_DIR}/orchestrator.env" '^ORCHESTRATOR$'
  if [[ "$(id -u)" -ne 0 || "${AGENTIC_SKIP_USER_CHECK:-0}" == "1" ]]; then
    for f in "${AGENTIC_USER_CONFIG_DIR}/versions.override.env" "${AGENTIC_USER_CONFIG_DIR}/components.override.env"; do
      load_env_file "$f" "$usr_vk"
    done
    load_env_file "${AGENTIC_USER_CONFIG_DIR}/orchestrator.override.env" '^ORCHESTRATOR$'
  fi
  ORCHESTRATOR="${ORCHESTRATOR:-gentle-shell}"
  export ORCHESTRATOR PATH="${AGENTIC_USER_BIN_DIR}:/usr/local/bin:${PATH}"
}

load_schedule_config() {
  SCHEDULE_ENABLED="true"; START_TIME="09:00"; STOP_TIME="00:00"
  SCHEDULE_TIMEZONE="America/Guayaquil"; SCHEDULE_DAYS="MON,TUE,WED,THU,FRI,SAT,SUN"
  GRACEFUL_SHUTDOWN_ENABLED="false"; ALLOW_BEST_EFFORT_NO_DRAIN="false"
  SHUTDOWN_RETRY_MINUTES="5"; SHUTDOWN_IDLE_MINUTES="10"
  load_env_file "${AGENTIC_ETC_DIR}/schedule.env" \
    '^(SCHEDULE_ENABLED|START_TIME|STOP_TIME|SCHEDULE_TIMEZONE|SCHEDULE_DAYS|GRACEFUL_SHUTDOWN_ENABLED|ALLOW_BEST_EFFORT_NO_DRAIN|SHUTDOWN_RETRY_MINUTES|SHUTDOWN_IDLE_MINUTES)$'
  export SCHEDULE_ENABLED START_TIME STOP_TIME SCHEDULE_TIMEZONE SCHEDULE_DAYS \
    GRACEFUL_SHUTDOWN_ENABLED ALLOW_BEST_EFFORT_NO_DRAIN SHUTDOWN_RETRY_MINUTES SHUTDOWN_IDLE_MINUTES
}

require_user() {
  [[ "${AGENTIC_SKIP_USER_CHECK:-0}" == "1" || "$(id -un)" == "$1" ]] && return 0
  log_err "Run as '$1' (current: '$(id -un)')."; return 1
}

require_x86_64() {
  [[ "${AGENTIC_SKIP_ARCH_CHECK:-0}" == "1" || "$(uname -m)" == "x86_64" ]] && return 0
  log_err "x86_64 required (got '$(uname -m)')."; return 1
}

acquire_lock() { mkdir -p "$(dirname "$1")"; exec 9>"$1"; flock 9; }
download_file() { curl -fsSL --proto '=https' --tlsv1.2 --retry 4 --retry-delay 2 "$1" -o "$2"; }

verify_sha256() {
  local file="$1" expected="$2" actual
  [[ "$expected" =~ ^[0-9a-fA-F]{64}$ ]] || { log_err "Invalid SHA-256."; return 1; }
  actual="$(sha256sum "$file" | awk '{print $1}')"
  [[ "${actual,,}" == "${expected,,}" ]] || { log_err "SHA-256 mismatch for $(basename "$file")."; return 1; }
}

is_enabled() { local val="${!1:-true}"; [[ "$val" == "true" || "$val" == "1" ]]; }

orchestrator_adapter_path() {
  local name="${1:-$ORCHESTRATOR}"
  [[ "$name" =~ ^[a-z][a-z0-9-]{0,31}$ ]] || { log_err "Invalid orchestrator '${name}'."; return 1; }
  local path="${AGENTIC_LIB_DIR}/orchestrators/${name}/adapter.sh"
  [[ -x "$path" ]] || { log_err "Adapter '${name}' missing at ${path}."; return 1; }
  printf '%s\n' "$path"
}

detect_active_coderabbit_reviews() {
  local count=0 out="" rc=0
  if [[ -n "${AGENTIC_MOCK_CODERABBIT_REVIEWS:-}" ]]; then
    count="${AGENTIC_MOCK_CODERABBIT_REVIEWS}"
  elif command -v pgrep >/dev/null 2>&1; then
    out="$(pgrep -f '(^|/)(coderabbit|cr)([[:space:]]+-[^[:space:]]+)*[[:space:]]+review([[:space:]]|$)' 2>/dev/null)" || rc=$?
    if [[ "$rc" -eq 0 && -n "$out" ]]; then
      count="$(printf '%s\n' "$out" | wc -l | tr -d '[:space:]')"
    elif [[ "$rc" -gt 1 ]]; then
      log_err "pgrep failed (${rc}); failing closed."
      printf '1\n'; return 0
    fi
  fi
  [[ "${count:-0}" -gt 0 ]] && { printf '%s\n' "$count"; return 0; }
  return 1
}

assert_no_active_workloads() {
  [[ "${1:-false}" == "true" ]] && { log_warn "Bypassing workload guard (--force)."; return 0; }
  local adapter activity status reviews
  adapter="$(orchestrator_adapter_path "$ORCHESTRATOR" 2>/dev/null)" || { log_err "Adapter '${ORCHESTRATOR}' missing (fail-closed)."; return 1; }
  activity="$("$adapter" activity 2>/dev/null)" || { log_err "Workload check failed."; return 1; }
  printf '%s' "$activity" | jq -e . >/dev/null 2>&1 || { log_err "Malformed activity JSON."; return 1; }
  status="$(printf '%s' "$activity" | jq -r '.status // "unknown"')"
  reviews="$(printf '%s' "$activity" | jq -r '.active_reviews // 0')"
  if [[ "$status" != "idle" || "$reviews" -gt 0 ]]; then
    log_err "Active workloads (status=${status}, reviews=${reviews})."; return 1
  fi
  detect_active_coderabbit_reviews >/dev/null && { log_err "Active CodeRabbit review."; return 1; }
  return 0
}

ensure_user_systemd_env() {
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"
}

npm_install_pinned() {
  local comp="$1" pkg="$2" bin="$3" ver="$4" prefix="${AGENTIC_NPM_PREFIX:-${HOME}/.local}" cur=""
  command -v npm >/dev/null 2>&1 || { log_err "npm required; install 'node' first."; return 1; }
  if command -v "$bin" >/dev/null 2>&1; then
    cur="$("$bin" --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?' | head -n 1 || true)"
  fi
  acquire_lock "${AGENTIC_USER_DATA_DIR}/npm.lock"
  [[ "$cur" == "$ver" ]] || npm install --global --prefix "$prefix" "${pkg}@${ver}"
  record_component_version "$comp" "$ver"
}

npm_remove_pkg() {
  local pkg="$1" prefix="${AGENTIC_NPM_PREFIX:-${HOME}/.local}"
  command -v npm >/dev/null 2>&1 || return 0
  acquire_lock "${AGENTIC_USER_DATA_DIR}/npm.lock"
  if [[ -d "${prefix}/lib/node_modules/${pkg}" ]] || npm list --global --prefix "$prefix" --depth=0 "$pkg" >/dev/null 2>&1; then
    npm uninstall --global --prefix "$prefix" "$pkg"
  fi
}

install_github_release_binary() {
  local comp="$1" repo="$2" bin="$3" req="$4" sums="$5" re="$6" pin_sha="${7:-}"
  local api="${AGENTIC_GITHUB_API_URL:-https://api.github.com}" dl="${AGENTIC_GITHUB_DOWNLOAD_URL:-https://github.com}" tag="$req"
  if [[ "$tag" == "latest" || -z "$tag" ]]; then
    tag="$(curl -fsSL --proto '=https' --tlsv1.2 --retry 4 "${api}/repos/${repo}/releases/latest" | jq -r '.tag_name // empty')"
    [[ -n "$tag" ]] || { log_err "Cannot resolve release tag for ${repo}."; return 1; }
  fi
  if [[ ! "$tag" =~ ^[A-Za-z0-9._+-]+$ || "$tag" == *".."* ]]; then
    log_err "Unsafe release tag '${tag}'."; return 1
  fi
  local base="${AGENTIC_USER_DATA_DIR}/${comp}"
  local dir="${base}/${tag}"
  mkdir -p "$AGENTIC_USER_BIN_DIR" "$base"
  acquire_lock "${base}/install.lock"
  if [[ ! -x "${dir}/${bin}" ]]; then
    local staging line sha asset found
    staging="$(mktemp -d "${base}/.${comp}.XXXXXX")"
    trap 'rm -rf -- "${staging:-}"' RETURN
    download_file "${dl}/${repo}/releases/download/${tag}/${sums}" "${staging}/${sums}"
    line="$(awk -v re="$re" '$2 ~ re {print; exit}' "${staging}/${sums}")"
    [[ -n "$line" ]] || { log_err "No matching archive in ${repo} ${tag} ${sums}."; return 1; }
    sha="$(awk '{print $1}' <<<"$line")"; asset="$(awk '{print $2}' <<<"$line")"
    asset="${asset#\*}"
    if [[ ! "$asset" =~ ^[A-Za-z0-9._-]+$ || "$asset" == *".."* ]]; then
      log_err "Unsafe archive filename '${asset}' in ${sums}."; return 1
    fi
    [[ -z "$pin_sha" || "${sha,,}" == "${pin_sha,,}" ]] || { log_err "Pinned SHA-256 mismatch for ${asset}."; return 1; }
    download_file "${dl}/${repo}/releases/download/${tag}/${asset}" "${staging}/${asset}"
    verify_sha256 "${staging}/${asset}" "$sha"
    mkdir -p "${staging}/x"
    tar -xzf "${staging}/${asset}" -C "${staging}/x"
    found="$(find "${staging}/x" -maxdepth 4 -type f -name "$bin" | head -n 1)"
    [[ -n "$found" ]] || { log_err "Binary '${bin}' missing from ${asset}."; return 1; }
    mkdir -p "$dir"; install -m 0755 "$found" "${dir}/${bin}"
  fi
  ln -sfn "${dir}/${bin}" "${AGENTIC_USER_BIN_DIR}/${bin}"
  record_component_version "$comp" "$tag"
  log_info "${comp} ${tag} ready."
}

history_file() { local d="${AGENTIC_USER_DATA_DIR}/history"; mkdir -p "$d"; printf '%s/%s.history\n' "$d" "$1"; }
record_component_version() {
  local c="$1" v="$2" f last; [[ -n "$v" ]] || return 0
  f="$(history_file "$c")"; last="$(tail -n 1 "$f" 2>/dev/null | awk '{print $2}' || true)"
  [[ "$last" == "$v" ]] || printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$v" >>"$f"
}
previous_component_version() {
  local f; f="$(history_file "$1")"
  [[ -r "$f" && "$(wc -l <"$f")" -ge 2 ]] || return 1
  tail -n 2 "$f" | head -n 1 | awk '{print $2}'
}
list_component_history() {
  local f; f="$(history_file "$1")"
  if [[ -r "$f" ]]; then cat "$f"; else log_info "No history for '$1'."; fi
}

load_user_secrets() {
  [[ "$(id -u)" -ne 0 || "${AGENTIC_SKIP_USER_CHECK:-0}" == "1" ]] || return 0
  load_env_file "${AGENTIC_USER_CONFIG_DIR}/secrets.env" '^(OPENAI_API_KEY|ANTHROPIC_API_KEY|GEMINI_API_KEY)$'
}

cleanup_skill_links() {
  local dir="$1" e t
  for e in "${dir}"/*; do
    [[ -L "$e" ]] || continue
    t="$(readlink "$e" || true)"
    [[ "$t" == "${AGENTIC_USER_DATA_DIR}/skills/coderabbitai/"* ]] && rm -f "$e"
  done
  return 0
}

sync_coderabbit_skills() {
  local dst="$1" s name linked=0
  mkdir -p "$dst"; cleanup_skill_links "$dst"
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

has_registered_skills() {
  ! is_enabled "ENABLE_CODERABBIT_SKILLS" ||
    [[ "$(find -L "$1" -maxdepth 2 -type f -name 'SKILL.md' 2>/dev/null | wc -l | tr -d '[:space:]')" -gt 0 ]]
}

emit_cli_activity_json() {
  local name="$1" re="$2" now_ep now_iso act=0 rev=0 st="idle" out="" rc=0 reasons=()
  now_ep="${AGENTIC_MOCK_NOW_EPOCH:-$(date -u +%s)}"
  now_iso="$(date -u -d "@${now_ep}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ -n "${AGENTIC_MOCK_CLI_PROCS:-}" ]]; then
    act="$AGENTIC_MOCK_CLI_PROCS"
    [[ "$act" -gt 0 ]] && reasons+=("${name} active (${act})")
  elif command -v pgrep >/dev/null 2>&1; then
    out="$(pgrep -u "$AGENTIC_DEV_USER" -f "$re" 2>/dev/null)" || rc=$?
    if [[ "$rc" -eq 0 && -n "$out" ]]; then
      act="$(printf '%s\n' "$out" | wc -l | tr -d '[:space:]')"
      reasons+=("${name} active (${act})")
    elif [[ "$rc" -gt 1 ]]; then
      st="unknown"; reasons+=("pgrep failed (${rc})")
    fi
  fi
  if out="$(detect_active_coderabbit_reviews 2>/dev/null)"; then
    rev="$out"; reasons+=("CodeRabbit reviews: ${rev}")
  fi
  [[ "$st" != "unknown" && $((act + rev)) -gt 0 ]] && st="active"
  reasons+=("CLI process probe lacks drain admission control")
  jq -n --arg n "$name" --arg ts "$now_iso" --arg st "$st" --argjson a "$act" --argjson r "$rev" \
    --argjson rs "$(printf '%s\n' "${reasons[@]}" | jq -R . | jq -s .)" \
    '{schema:"agentic.activity/v1",orchestrator:$n,timestamp:$ts,status:$st,active_sessions:$a,subagents:0,background_jobs:0,queued_tasks:0,pending_approvals:0,active_reviews:$r,activity_coverage:"partial",admission_control_supported:false,safe_for_auto_shutdown:false,reasons:$rs}'
}
