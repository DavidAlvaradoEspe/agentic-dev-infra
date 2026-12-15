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
apt-get -o DPkg::Lock::Timeout=120 install -y ca-certificates curl dbus-user-session git iptables jq python3 tmux uidmap unzip xz-utils

if [[ -r /etc/agentic/bootstrap.env ]]; then
  BOOTSTRAP_SSM_PATH="$(awk -F= '$1=="BOOTSTRAP_SSM_PATH"{print $2}' /etc/agentic/bootstrap.env)"
  BOOTSTRAP_BUNDLE_SHA256="$(awk -F= '$1=="BOOTSTRAP_BUNDLE_SHA256"{print $2}' /etc/agentic/bootstrap.env)"
  BOOTSTRAP_CHUNK_COUNT="$(awk -F= '$1=="BOOTSTRAP_CHUNK_COUNT"{print $2}' /etc/agentic/bootstrap.env)"
  command -v aws >/dev/null 2>&1 || snap install aws-cli --channel=v2/stable --classic
  aws_bin="$(command -v aws 2>/dev/null || echo /snap/bin/aws)"
  bundle_b64="$("$aws_bin" ssm get-parameters-by-path --region "$region" --path "$BOOTSTRAP_SSM_PATH" --recursive --output json | jq -r --argjson n "$BOOTSTRAP_CHUNK_COUNT" 'if (.Parameters|length) != $n then error("chunk count mismatch") else (.Parameters | sort_by(.Name) | map(.Value) | join("")) end')"
  actual_sha="$(printf '%s' "$bundle_b64" | sha256sum | awk '{print $1}')"
  [[ "${actual_sha,,}" == "${BOOTSTRAP_BUNDLE_SHA256,,}" ]] || { echo "Bootstrap bundle SHA-256 mismatch" >&2; exit 1; }
  printf '%s' "$bundle_b64" | python3 -c '
import base64, gzip, json, os, pathlib, sys
root = pathlib.Path("/usr/local/lib/agentic").resolve()
files = json.loads(gzip.decompress(base64.b64decode(sys.stdin.read())).decode("utf-8"))
for rel, content in files.items():
    if os.path.isabs(rel) or ".." in pathlib.PurePosixPath(rel).parts:
        raise ValueError(f"Unsafe path: {rel}")
    dst = (root / rel).resolve()
    dst.relative_to(root)
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(content, encoding="utf-8")
    os.chmod(dst, 0o644 if rel.endswith(".env") else 0o755)
'
fi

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

find /usr/local/lib/agentic -type f ! -name '*.env' -exec chmod 0755 {} +
ln -sfn /usr/local/lib/agentic/agentic-ctl /usr/local/bin/agentic-ctl
ln -sfn /usr/local/lib/agentic/agentic-home /usr/local/bin/agentic-home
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
