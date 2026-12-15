#!/usr/bin/env bash
set -euo pipefail
umask 077
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

SKILLS_DIR="${HOME}/.gemini/skills"
INSTALL_URL="${AGENTIC_AGY_INSTALL_URL:-https://antigravity.google/cli/install.sh}"

cmd_install() {
  require_user "$AGENTIC_DEV_USER"; require_x86_64
  local target="${AGENTIC_TARGET_VERSION:-}" base="${AGENTIC_USER_DATA_DIR}/antigravity" staging ver
  mkdir -p "$AGENTIC_USER_BIN_DIR" "$base"
  if [[ -n "$target" ]]; then
    if [[ ! "$target" =~ ^[A-Za-z0-9._+-]+$ || "$target" == *".."* ]]; then
      log_err "Invalid AGENTIC_TARGET_VERSION '${target}'."; return 1
    fi
    if [[ -x "${base}/${target}/agy" ]]; then
      ln -sfn "${base}/${target}/agy" "${AGENTIC_USER_BIN_DIR}/agy"
      record_component_version "antigravity" "$target"
      log_info "Antigravity CLI (${target}) restored from local cache."
      return 0
    fi
    log_err "Antigravity installer does not support downloading arbitrary version '${target}' and no cached copy exists at ${base}/${target}/agy."
    return 1
  fi
  staging="$(mktemp -d "${TMPDIR:-/tmp}/agy-install.XXXXXX")"
  trap 'rm -rf -- "${staging:-}"' RETURN
  mkdir -p "${staging}/bin"
  download_file "$INSTALL_URL" "${staging}/install.sh"
  bash "${staging}/install.sh" --dir "${staging}/bin"
  [[ -x "${staging}/bin/agy" ]] || { log_err "Antigravity binary missing after install."; return 1; }
  ver="$("${staging}/bin/agy" --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?' | head -n 1 || echo installed)"
  mkdir -p "${base}/${ver}"
  install -m 0755 "${staging}/bin/agy" "${base}/${ver}/agy"
  ln -sfn "${base}/${ver}/agy" "${AGENTIC_USER_BIN_DIR}/agy"
  record_component_version "antigravity" "$ver"
  log_info "Antigravity CLI (${ver}) ready. Sign in: agy login --no-browser"
}

case "${1:-}" in
  metadata) jq -n --arg s "$SKILLS_DIR" '{schema:"agentic.orchestrator-metadata/v1",name:"antigravity",bin:"agy",skills_dir:$s,activity_coverage:"partial",admission_control_supported:false,safe_for_auto_shutdown:false,state_dirs:["~/.gemini/antigravity-cli","~/.gemini/skills"]}' ;;
  install | update) cmd_install ;;
  uninstall) require_user "$AGENTIC_DEV_USER"; cleanup_skill_links "$SKILLS_DIR"; rm -f "${AGENTIC_USER_BIN_DIR}/agy"; log_info "Uninstalled agy; preserved ~/.gemini and repos." ;;
  configure) require_user "$AGENTIC_DEV_USER"; sync_coderabbit_skills "$SKILLS_DIR" ;;
  start | stop | resume) exit 0 ;;
  health) command -v agy >/dev/null 2>&1 && agy --version >/dev/null 2>&1 && has_registered_skills "$SKILLS_DIR" ;;
  activity) emit_cli_activity_json "antigravity" '(^|/)agy([[:space:]]|$)' ;;
  drain) log_warn "drain unsupported; failing closed."; exit 2 ;;
  *) log_err "Unknown cmd '${1:-}'"; exit 1 ;;
esac
