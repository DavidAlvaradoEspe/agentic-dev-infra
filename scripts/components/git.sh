#!/usr/bin/env bash
set -euo pipefail
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"

case "${1:-}" in
  install | update)
    require_user "root"; export DEBIAN_FRONTEND=noninteractive
    apt-get -o DPkg::Lock::Timeout=120 update
    apt-get -o DPkg::Lock::Timeout=120 install -y git ;;
  remove) log_err "Refusing to remove git."; exit 1 ;;
  health) command -v git >/dev/null 2>&1 && git --version >/dev/null 2>&1 ;;
  version) git --version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
