#!/usr/bin/env bash
set -euo pipefail
umask 077
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

install_or_update() {
  require_user "$AGENTIC_DEV_USER"; require_x86_64
  local ver="${AGENTIC_TARGET_VERSION:-$NODE_VERSION}" sha="" archive base home dist staging b
  [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { log_err "Invalid NODE_VERSION '${ver}'."; return 1; }
  [[ "$ver" == "$NODE_VERSION" ]] && sha="${NODE_SHA256:-}"
  archive="node-v${ver}-linux-x64.tar.xz"
  base="${AGENTIC_USER_DATA_DIR}/node"; home="${base}/node-${ver}"
  dist="${AGENTIC_NODE_DIST_URL:-https://nodejs.org/dist}"
  mkdir -p "$AGENTIC_USER_BIN_DIR" "$base"
  acquire_lock "${base}/install.lock"
  if [[ ! -x "${home}/bin/node" ]]; then
    staging="$(mktemp -d "${base}/.node.XXXXXX")"
    trap 'rm -rf -- "${staging:-}"' RETURN
    download_file "${dist}/v${ver}/${archive}" "${staging}/${archive}"
    if [[ -z "$sha" ]]; then
      download_file "${dist}/v${ver}/SHASUMS256.txt" "${staging}/SHASUMS256.txt"
      sha="$(awk -v f="$archive" '$2 == f {print $1}' "${staging}/SHASUMS256.txt")"
      [[ -n "$sha" ]] || { log_err "Missing checksum for ${archive}."; return 1; }
    fi
    verify_sha256 "${staging}/${archive}" "$sha"
    mkdir -p "${staging}/n"
    tar -xJf "${staging}/${archive}" -C "${staging}/n" --strip-components=1
    mv -T "${staging}/n" "$home"
  fi
  for b in node npm npx; do ln -sfn "${home}/bin/${b}" "${AGENTIC_USER_BIN_DIR}/${b}"; done
  record_component_version "node" "$ver"
  log_info "Node v${ver} ready."
}

case "${1:-}" in
  install | update) install_or_update ;;
  remove) require_user "$AGENTIC_DEV_USER"; rm -f "${AGENTIC_USER_BIN_DIR}"/{node,npm,npx} ;;
  health) command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 && node --version >/dev/null 2>&1 ;;
  version) node --version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
