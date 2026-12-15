#!/usr/bin/env bash
set -euo pipefail
umask 077
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

SKILLS_DIR="${HOME}/.agents/skills"

case "${1:-}" in
  metadata) jq -n --arg s "$SKILLS_DIR" --arg v "${CODEX_VERSION:-}" '{schema:"agentic.orchestrator-metadata/v1",name:"codex",bin:"codex",version_pin:$v,skills_dir:$s,activity_coverage:"partial",admission_control_supported:false,safe_for_auto_shutdown:false,state_dirs:["~/.codex","~/.agents/skills"]}' ;;
  install | update) "${AGENTIC_LIB_DIR}/components/codex.sh" "$1" ;;
  uninstall) require_user "$AGENTIC_DEV_USER"; cleanup_skill_links "$SKILLS_DIR"; "${AGENTIC_LIB_DIR}/components/codex.sh" remove ;;
  configure) require_user "$AGENTIC_DEV_USER"; sync_coderabbit_skills "$SKILLS_DIR" ;;
  start | stop | resume) exit 0 ;;
  health) "${AGENTIC_LIB_DIR}/components/codex.sh" health && has_registered_skills "$SKILLS_DIR" ;;
  activity) emit_cli_activity_json "codex" '(^|/)codex([[:space:]]|$)' ;;
  drain) log_warn "drain unsupported; failing closed."; exit 2 ;;
  *) log_err "Unknown cmd '${1:-}'"; exit 1 ;;
esac
