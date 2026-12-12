#!/usr/bin/env bash
set -euo pipefail
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"

case "${1:-}" in
  install | update)
    require_user "root"; export DEBIAN_FRONTEND=noninteractive
    install -m 0755 -d /usr/share/keyrings
    download_file https://pkgs.tailscale.com/stable/ubuntu/noble.noarmor.gpg /usr/share/keyrings/tailscale-archive-keyring.gpg
    chmod 0644 /usr/share/keyrings/tailscale-archive-keyring.gpg
    download_file https://pkgs.tailscale.com/stable/ubuntu/noble.tailscale-keyring.list /etc/apt/sources.list.d/tailscale.list
    chmod 0644 /etc/apt/sources.list.d/tailscale.list
    apt-get -o DPkg::Lock::Timeout=120 update
    apt-get -o DPkg::Lock::Timeout=120 install -y tailscale
    systemctl enable --now tailscaled.service ;;
  remove) log_err "Remove tailscale explicitly from Session Manager."; exit 1 ;;
  health) command -v tailscale >/dev/null 2>&1 && systemctl is-active --quiet tailscaled.service ;;
  version) tailscale version 2>/dev/null | head -n 1 || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
