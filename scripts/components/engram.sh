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
    require_x86_64
    req="${AGENTIC_TARGET_VERSION:-$ENGRAM_VERSION}"
    pin_sha=""
    [[ "$req" == "$ENGRAM_VERSION" ]] && pin_sha="${ENGRAM_SHA256:-}"
    install_github_release_binary "engram" "Gentleman-Programming/engram" "engram" \
      "$req" "checksums.txt" 'linux.*(amd64|x86_64).*\.tar\.gz$' "$pin_sha"
    ;;
  remove)
    require_user "$AGENTIC_DEV_USER"
    rm -f "${AGENTIC_USER_BIN_DIR}/engram"
    log_info "Removed engram symlink. Persistent memory and cached versions preserved."
    ;;
  health) command -v engram >/dev/null 2>&1 && engram version >/dev/null 2>&1 ;;
  version) engram version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
