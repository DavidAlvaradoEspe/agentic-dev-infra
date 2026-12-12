#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ "$(id -un)" != developer || "$(uname -m)" != x86_64 ]]; then
  printf 'Run this as developer on the Ubuntu x86-64 workstation.\n' >&2
  exit 1
fi
if [[ ! -f /var/lib/agentic-dev-infra/host-ready ]]; then
  printf 'Host bootstrap is incomplete. Check cloud-init from Session Manager.\n' >&2
  exit 1
fi

node_version=22.24.0
node_sha256=d97f6cf3dcda8aac8401ffc168b0e6b6debb387a10816752e40e4bc88de33fa2
archive="node-v$node_version-linux-x64.tar.xz"
node_home="$HOME/.local/share/agentic-dev-infra/node-$node_version"

mkdir -p "$HOME/.local/bin" "$(dirname "$node_home")"
exec 9>"$(dirname "$node_home")/install.lock"
flock 9

if [[ ! -x "$node_home/bin/node" ]]; then
  staging="$(mktemp -d "$(dirname "$node_home")/.node.XXXXXX")"
  trap 'rm -rf -- "$staging"' EXIT
  curl -fsSL --retry 4 "https://nodejs.org/dist/v$node_version/$archive" -o "$staging/$archive"
  (cd "$staging" && printf '%s  %s\n' "$node_sha256" "$archive" | sha256sum --check --strict)
  mkdir "$staging/node"
  tar -xJf "$staging/$archive" -C "$staging/node" --strip-components=1
  mv -T "$staging/node" "$node_home"
fi

for binary in node npm npx; do
  ln -sfn "$node_home/bin/$binary" "$HOME/.local/bin/$binary"
done
export PATH="$HOME/.local/bin:$PATH"

npm install --global --prefix "$HOME/.local" \
  '@earendil-works/pi-coding-agent@1.2.0' 'gentle-pi@5.3.0' '@openai/codex@0.177.3'

# Use the isolated Gentle Shell workspace and let upstream install its memory companion.
export GENTLE_AI_TELEMETRY=0
gentle-shell setup
# Drop the optional web extension and its transitive dependencies.
gentle-shell remove npm:pi-web-access

# Tailscale SSH may not create a PAM login session. Linger provides the user bus.
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
if ! systemctl --user cat docker.service >/dev/null 2>&1 ||
   ! docker --context=default context inspect rootless >/dev/null 2>&1; then
  dockerd-rootless-setuptool.sh install
fi
systemctl --user enable --now docker.service
docker --context rootless info --format '{{json .SecurityOptions}}' | grep -q rootless

printf 'Toolchain ready. Reconnect to refresh PATH, then start gentle-shell or run codex login --device-auth.\n'
