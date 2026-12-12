#!/usr/bin/env bash
set -euo pipefail
umask 077
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

case "${1:-}" in
  install | update)
    require_user "$AGENTIC_DEV_USER"
    ver="${AGENTIC_TARGET_VERSION:-$CODEX_VERSION}"
    npm_install_pinned "codex" "@openai/codex" "codex" "$ver"
    log_info "Codex CLI ${ver} ready. Authenticate with ChatGPT subscription: codex login --device-auth"
    ;;
  remove)
    require_user "$AGENTIC_DEV_USER"
    npm_remove_pkg "@openai/codex"
    log_info "Removed Codex package. Credentials under ~/.codex preserved."
    ;;
  health) command -v codex >/dev/null 2>&1 && codex --version >/dev/null 2>&1 ;;
  version) codex --version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
