#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

region="${1:?Usage: agentic-bootstrap-host AWS_REGION}"
[[ -f /var/lib/agentic-dev-infra/host-ready ]] && exit 0

snap list amazon-ssm-agent >/dev/null 2>&1 || snap install amazon-ssm-agent --classic
snap start --enable amazon-ssm-agent
systemctl mask --now ssh.socket ssh.service
chmod 0700 /home/developer

apt-get -o DPkg::Lock::Timeout=120 update
apt-get -o DPkg::Lock::Timeout=120 install -y ca-certificates curl dbus-user-session git iptables jq tmux uidmap unzip xz-utils

cat >/etc/systemd/system/agentic-imds.service <<'EOF'
[Unit]
Description=Restrict EC2 IMDS to root
Before=tailscaled.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '/usr/sbin/iptables -C OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT || /usr/sbin/iptables -I OUTPUT -d 169.254.169.254 -m owner ! --uid-owner 0 -j REJECT'
[Install]
WantedBy=multi-user.target
EOF
install -d /etc/systemd/system/tailscaled.service.d
printf '[Unit]\nRequires=agentic-imds.service\nAfter=agentic-imds.service\n' >/etc/systemd/system/tailscaled.service.d/imds.conf
systemctl daemon-reload
systemctl enable --now agentic-imds.service

ln -sfn /usr/local/lib/agentic/agentic-ctl /usr/local/bin/agentic-ctl
ln -sfn /usr/local/lib/agentic/scheduling/schedule-ctl.sh /usr/local/bin/agentic-schedule
ln -sfn /usr/local/lib/agentic/scheduling/shutdown-guard.sh /usr/local/bin/agentic-shutdown-guard

install -d -m 0700 -o developer -g developer \
  /home/developer/workspace /home/developer/workspace/repos /home/developer/workspace/worktrees \
  /home/developer/.config /home/developer/.config/agentic \
  /home/developer/.local /home/developer/.local/bin /home/developer/.local/share /home/developer/.local/share/agentic

/usr/local/bin/agentic-ctl install host
loginctl enable-linger developer
/usr/local/bin/agentic-schedule apply

install -d /var/lib/agentic-dev-infra
touch /var/lib/agentic-dev-infra/host-ready
printf 'Host ready in %s. Enroll Tailscale, then run agentic-ctl install user as developer.\n' "$region"
