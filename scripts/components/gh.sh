#!/usr/bin/env bash
set -euo pipefail
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"

case "${1:-}" in
  install | update)
    require_user "root"; export DEBIAN_FRONTEND=noninteractive
    install -m 0755 -d /etc/apt/keyrings
    download_file https://cli.github.com/packages/githubcli-archive-keyring.gpg /etc/apt/keyrings/githubcli-archive-keyring.gpg
    chmod 0644 /etc/apt/keyrings/githubcli-archive-keyring.gpg
    printf 'deb [arch=%s signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' "$(dpkg --print-architecture)" >/etc/apt/sources.list.d/github-cli.list
    chmod 0644 /etc/apt/sources.list.d/github-cli.list
    apt-get -o DPkg::Lock::Timeout=120 update
    apt-get -o DPkg::Lock::Timeout=120 install -y gh ;;
  remove) require_user "root"; DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 remove -y gh ;;
  health) command -v gh >/dev/null 2>&1 && gh --version >/dev/null 2>&1 ;;
  version) gh --version 2>/dev/null | head -n 1 || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
