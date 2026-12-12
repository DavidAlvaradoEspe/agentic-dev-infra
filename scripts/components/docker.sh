#!/usr/bin/env bash
set -euo pipefail
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

install_host() {
  require_user "root"
  export DEBIAN_FRONTEND=noninteractive
  install -m 0755 -d /etc/apt/keyrings
  download_file https://download.docker.com/linux/ubuntu/gpg /etc/apt/keyrings/docker.asc
  chmod 0644 /etc/apt/keyrings/docker.asc
  printf 'Types: deb\nURIs: https://download.docker.com/linux/ubuntu\nSuites: noble\nComponents: stable\nArchitectures: amd64\nSigned-By: /etc/apt/keyrings/docker.asc\n' >/etc/apt/sources.list.d/docker.sources
  chmod 0644 /etc/apt/sources.list.d/docker.sources
  systemctl mask --now docker.service docker.socket containerd.service
  apt-get -o DPkg::Lock::Timeout=120 update
  apt-get -o DPkg::Lock::Timeout=120 install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
}

install_rootless() {
  local action="${1:-install}"
  require_user "$AGENTIC_DEV_USER"; umask 077; ensure_user_systemd_env
  if ! systemctl --user cat docker.service >/dev/null 2>&1 || ! docker --context=default context inspect rootless >/dev/null 2>&1; then
    dockerd-rootless-setuptool.sh install
  fi
  if [[ "$action" == "update" ]]; then systemctl --user enable --now docker.service && systemctl --user restart docker.service
  else systemctl --user enable --now docker.service; fi
  docker --context rootless info --format '{{json .SecurityOptions}}' | grep -q rootless
}

case "${1:-}:${2:-rootless}" in
  install:host | update:host) install_host ;;
  remove:host) require_user "root"; DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 remove -y docker-ce docker-ce-cli containerd.io docker-ce-rootless-extras ;;
  health:host) command -v docker >/dev/null 2>&1 && [[ "$(systemctl is-enabled docker.service 2>/dev/null || true)" == "masked" ]] ;;
  install:rootless | update:rootless) install_rootless "$1" ;;
  remove:rootless) require_user "$AGENTIC_DEV_USER"; ensure_user_systemd_env; systemctl --user disable --now docker.service >/dev/null 2>&1 || true; command -v dockerd-rootless-setuptool.sh >/dev/null 2>&1 && dockerd-rootless-setuptool.sh uninstall || true ;;
  health:rootless) ensure_user_systemd_env; command -v docker >/dev/null 2>&1 && docker --context rootless info --format '{{json .SecurityOptions}}' 2>/dev/null | grep -q rootless ;;
  version:*) docker --version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version> <host|rootless>"; exit 1 ;;
esac
