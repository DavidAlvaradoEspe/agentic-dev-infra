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
    ver="${AGENTIC_TARGET_VERSION:-$PI_VERSION}"
    npm_install_pinned "pi" "@earendil-works/pi-coding-agent" "pi" "$ver"
    log_info "Pi coding agent ${ver} ready."
    ;;
  remove)
    require_user "$AGENTIC_DEV_USER"
    npm_remove_pkg "@earendil-works/pi-coding-agent"
    log_info "Removed Pi package. User config under ~/.pi preserved."
    ;;
  health) command -v pi >/dev/null 2>&1 && pi --version >/dev/null 2>&1 ;;
  version) pi --version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
