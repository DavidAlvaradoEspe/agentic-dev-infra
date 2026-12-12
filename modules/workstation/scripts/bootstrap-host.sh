#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

region="${1:?Usage: agentic-bootstrap-host AWS_REGION}"
if [[ -f /var/lib/agentic-dev-infra/host-ready ]]; then
  exit 0
fi

# Use Canonical's preinstalled Snap agent or recover it from the Snap store.
if ! snap list amazon-ssm-agent >/dev/null 2>&1; then
  snap install amazon-ssm-agent --classic
fi
snap start --enable amazon-ssm-agent
systemctl mask --now ssh.socket ssh.service
chmod 0700 /home/developer

apt-get -o DPkg::Lock::Timeout=120 update
apt-get -o DPkg::Lock::Timeout=120 install -y \
  ca-certificates curl dbus-user-session git iptables tmux uidmap xz-utils

# Persist AWS's root-only IMDS rule before the device can be enrolled in Tailscale.
cat >/etc/systemd/system/agentic-imds.service <<'EOF'
[Unit]
Description=Restrict EC2 instance metadata to root
Before=tailscaled.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '/usr/sbin/iptables -C OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT || /usr/sbin/iptables -I OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT'

[Install]
WantedBy=multi-user.target
EOF
install -d /etc/systemd/system/tailscaled.service.d
cat >/etc/systemd/system/tailscaled.service.d/imds.conf <<'EOF'
[Unit]
Requires=agentic-imds.service
After=agentic-imds.service
EOF
systemctl daemon-reload
systemctl enable --now agentic-imds.service

# Signed APT repositories, using each vendor's scoped keyring.
install -m 0755 -d /etc/apt/keyrings
curl -fsSL --retry 4 https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
cat >/etc/apt/sources.list.d/docker.sources <<'EOF'
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: noble
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
EOF

curl -fsSL --retry 4 https://pkgs.tailscale.com/stable/ubuntu/noble.noarmor.gpg \
  -o /usr/share/keyrings/tailscale-archive-keyring.gpg
curl -fsSL --retry 4 https://pkgs.tailscale.com/stable/ubuntu/noble.tailscale-keyring.list \
  -o /etc/apt/sources.list.d/tailscale.list

# Keep the packaged system daemon masked. The developer runs a rootless daemon.
systemctl mask --now docker.service docker.socket containerd.service
apt-get -o DPkg::Lock::Timeout=120 update
apt-get -o DPkg::Lock::Timeout=120 install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras tailscale

loginctl enable-linger developer
systemctl enable --now tailscaled.service

install -d /var/lib/agentic-dev-infra
touch /var/lib/agentic-dev-infra/host-ready
printf 'Host ready in %s. Enroll Tailscale from Session Manager.\n' "$region"
