#!/usr/bin/env bash
set -euo pipefail

# Backward-compatible entrypoint delegating to the modular lifecycle CLI.
if [[ "$(id -un)" != developer || "$(uname -m)" != x86_64 ]]; then
  printf 'Run this as developer on the Ubuntu x86-64 workstation.\n' >&2
  exit 1
fi
if [[ ! -f /var/lib/agentic-dev-infra/host-ready ]]; then
  printf 'Host bootstrap is incomplete. Check cloud-init from Session Manager.\n' >&2
  exit 1
fi

exec /usr/local/bin/agentic-ctl install user "$@"
