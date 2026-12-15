#!/usr/bin/env bash
set -euo pipefail
umask 077
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

SKILLS_DIR="${HOME}/.claude/skills"
INSTALL_URL="${AGENTIC_CLAUDE_INSTALL_URL:-https://claude.ai/install.sh}"

cmd_install() {
  require_user "$AGENTIC_DEV_USER"; require_x86_64
  local target="${AGENTIC_TARGET_VERSION:-}" staging ver
  if [[ -n "$target" && ! "$target" =~ ^(stable|latest|[0-9]+\.[0-9]+\.[0-9]+(-[^[:space:]]+)?)$ ]]; then
    log_err "Invalid AGENTIC_TARGET_VERSION '${target}'."; return 1
  fi
  staging="$(mktemp -d "${TMPDIR:-/tmp}/claude-install.XXXXXX")"
  trap 'rm -rf -- "${staging:-}"' RETURN
  download_file "$INSTALL_URL" "${staging}/install.sh"
  if [[ -n "$target" ]]; then
    bash "${staging}/install.sh" "$target"
  else
    bash "${staging}/install.sh"
  fi
  ver="$(claude --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?' | head -n 1 || echo installed)"
  if [[ -n "$target" && "$target" != "stable" && "$target" != "latest" && "$ver" != "$target" ]]; then
    log_err "Expected Claude Code '${target}', got '${ver}'."
    return 1
  fi
  record_component_version "claude-code" "$ver"
  log_info "Claude Code (${ver}) ready. Sign in: claude auth login"
}

case "${1:-}" in
  metadata) jq -n --arg s "$SKILLS_DIR" '{schema:"agentic.orchestrator-metadata/v1",name:"claude-code",bin:"claude",skills_dir:$s,activity_coverage:"partial",admission_control_supported:false,safe_for_auto_shutdown:false,state_dirs:["~/.claude","~/.local/share/claude"]}' ;;
  install | update) cmd_install ;;
  uninstall) require_user "$AGENTIC_DEV_USER"; cleanup_skill_links "$SKILLS_DIR"; rm -f "${AGENTIC_USER_BIN_DIR}/claude"; log_info "Uninstalled claude; preserved ~/.claude and repos." ;;
  configure) require_user "$AGENTIC_DEV_USER"; sync_coderabbit_skills "$SKILLS_DIR" ;;
  start | stop | resume) exit 0 ;;
  health) command -v claude >/dev/null 2>&1 && claude --version >/dev/null 2>&1 && has_registered_skills "$SKILLS_DIR" ;;
  activity) emit_cli_activity_json "claude-code" '(^|/)claude([[:space:]]|$)' ;;
  drain) log_warn "drain unsupported; failing closed."; exit 2 ;;
  *) log_err "Unknown cmd '${1:-}'"; exit 1 ;;
esac
