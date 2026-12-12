#!/usr/bin/env bash
set -euo pipefail
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

INSTALL_URL="${AGENTIC_CODERABBIT_INSTALL_URL:-https://cli.coderabbit.ai/install.sh}"
INSTALL_DIR="${CODERABBIT_CLI_INSTALL_DIR:-/usr/local/lib/coderabbit}"
BIN_DIR="${AGENTIC_SYSTEM_BIN_DIR:-/usr/local/bin}"

validate_install_dir() {
  [[ "$INSTALL_DIR" =~ ^/(usr/local/lib|opt|tmp)/[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ && "$INSTALL_DIR" != *".."* ]] || {
    log_err "Unsafe CODERABBIT_CLI_INSTALL_DIR '${INSTALL_DIR}'."; return 1
  }
}

install_or_update() {
  require_user "root"; require_x86_64; validate_install_dir
  local ver="${AGENTIC_TARGET_VERSION:-${CODERABBIT_CLI_VERSION:-}}" staging installed
  if [[ -n "$ver" && ! "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$ ]]; then
    log_err "Invalid CODERABBIT_CLI_VERSION '${ver}' (use semver without leading 'v')."; return 1
  fi
  staging="$(mktemp -d /tmp/coderabbit-install.XXXXXX)"
  trap 'rm -rf -- "${staging:-}"' RETURN
  download_file "$INSTALL_URL" "${staging}/install.sh"
  [[ -z "${CODERABBIT_INSTALLER_SHA256:-}" ]] || verify_sha256 "${staging}/install.sh" "$CODERABBIT_INSTALLER_SHA256"
  install -d -m 0755 "$INSTALL_DIR" "$BIN_DIR"
  if [[ -n "$ver" ]]; then
    env CODERABBIT_INSTALL_DIR="$INSTALL_DIR" CODERABBIT_VERSION="$ver" sh "${staging}/install.sh"
  else
    env CODERABBIT_INSTALL_DIR="$INSTALL_DIR" sh "${staging}/install.sh"
  fi
  chmod -R a+rX "$INSTALL_DIR"
  if [[ -x "${INSTALL_DIR}/coderabbit" ]]; then ln -sfn "${INSTALL_DIR}/coderabbit" "${BIN_DIR}/coderabbit"
  elif [[ -x "${INSTALL_DIR}/bin/coderabbit" ]]; then ln -sfn "${INSTALL_DIR}/bin/coderabbit" "${BIN_DIR}/coderabbit"
  else log_err "coderabbit binary missing under ${INSTALL_DIR}."; return 1; fi
  if [[ -x "${INSTALL_DIR}/cr" ]]; then ln -sfn "${INSTALL_DIR}/cr" "${BIN_DIR}/cr"
  elif [[ -x "${INSTALL_DIR}/bin/cr" ]]; then ln -sfn "${INSTALL_DIR}/bin/cr" "${BIN_DIR}/cr"
  else ln -sfn "${BIN_DIR}/coderabbit" "${BIN_DIR}/cr"; fi
  installed="$("${BIN_DIR}/coderabbit" --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 || printf '%s' "${ver:-latest}")"
  record_component_version "coderabbit-cli" "$installed" || true
  log_info "CodeRabbit CLI ${installed} ready."
}

case "${1:-}" in
  install | update) install_or_update ;;
  remove) require_user "root"; validate_install_dir; rm -f "${BIN_DIR}/coderabbit" "${BIN_DIR}/cr"; rm -rf -- "$INSTALL_DIR" ;;
  health)
    bin="${BIN_DIR}/coderabbit"; [[ -x "$bin" ]] || bin="$(command -v coderabbit 2>/dev/null || true)"
    [[ -n "$bin" ]] && "$bin" --version >/dev/null 2>&1 ;;
  version) "${BIN_DIR}/coderabbit" --version 2>/dev/null || coderabbit --version 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|version>"; exit 1 ;;
esac
