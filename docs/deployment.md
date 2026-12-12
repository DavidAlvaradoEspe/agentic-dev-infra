# Deployment and operations

Run Terraform and the AWS CLI locally. Run the workstation commands in an EC2 session.

## 1. Configure AWS and Terraform

Use a short-lived federated AWS session with permissions to create the stack and manage AWS Budgets. Install the AWS CLI v2 and Session Manager plugin. For routine administration, grant StartSession for this instance and the approved session document and restrict session resume and termination to the caller's own sessions. [AWS CLI federation](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-sso.html), [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html), [Session Manager IAM examples](https://docs.aws.amazon.com/systems-manager/latest/userguide/getting-started-restrict-access-examples.html)

Copy terraform.tfvars.example to terraform.tfvars. Set alert_email to a mailbox you control and leave scheduling disabled for the smoke test. The default budget covers account-wide spending. For a stack-tagged budget, activate the user-defined Project cost allocation tag in AWS Billing before setting project_budget to true. Untagged charges can fall outside the tag filter. [Cost allocation tags](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/activating-tags.html)

Set ubuntu_ami_id to a Canonical Ubuntu 24.04 server AMI in your stack region. The example ID is a placeholder. The following command resolves an AMI to pin. Changing the pin later replaces the workstation, so back up its files and review the plan before changing it.

```sh
aws ssm get-parameter --region us-east-1 --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id --query Parameter.Value --output text
```

[Canonical AMI discovery](https://ubuntu.com/aws/docs/aws-how-to/instances/find-ubuntu-images/)

Terraform defaults to local state. Protect state and plan files with OS permissions. For a shared deployment, configure an existing encrypted and versioned S3 backend with use_lockfile before applying. Manage that bucket separately from this stack. [Terraform S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)

## 2. Plan and deploy

```sh
aws sts get-caller-identity
terraform init -input=false -lockfile=readonly
terraform validate
terraform plan -out=workstation.tfplan
terraform show workstation.tfplan
terraform apply workstation.tfplan
terraform output -raw ssm_command
```

Confirm the SNS subscription from the email AWS sends. Check the budget in Billing and the EC2 alarms in CloudWatch. After Systems Manager registers the instance, run the printed ssm_command and check bootstrap.

```bash
sudo cloud-init status --wait --long
test -f /var/lib/agentic-dev-infra/host-ready
sudo systemctl is-active tailscaled agentic-imds
sudo snap services amazon-ssm-agent
```

## 3. Enroll Tailscale

In your tailnet's access policy, add the host tag and restrict SSH to the authorized identity and local account. Replace the sample identity, merge these entries into your policy, and narrow any existing wildcard rules that also apply to this host. Tailscale allow rules are additive.

```json
{
  "tagOwners": {
    "tag:agentic-dev": ["autogroup:admin"]
  },
  "grants": [
    {"src": ["dev@example.com"], "dst": ["tag:agentic-dev"], "ip": ["tcp:22"]}
  ],
  "ssh": [
    {"action": "check", "src": ["dev@example.com"], "dst": ["tag:agentic-dev"], "users": ["developer"]}
  ]
}
```

From Session Manager, enroll the host as a tailnet admin. Visit the URL printed by tailscale up and approve the device if required.

```bash
sudo tailscale up --ssh --advertise-tags=tag:agentic-dev --hostname=agentic-dev
tailscale status
tailscale ip -4
```

Install Tailscale on desktop, iOS, or Android and join the same tailnet. Run the command below from a desktop. On mobile, enter the same host and username in an SSH-capable terminal app and complete the browser reauthentication prompt if shown. Use the Tailscale IPv4 if the client cannot resolve the MagicDNS name. [Tailscale clients](https://tailscale.com/docs/install), [Tailscale SSH](https://tailscale.com/docs/features/tailscale-ssh), [Grants syntax](https://tailscale.com/docs/reference/syntax/grants)

```sh
ssh developer@agentic-dev
```

## 4. Install and authenticate the development tools

Run the installer as developer. The script verifies the pinned Node archive, installs Pi, Gentle Shell, and Codex, runs Gentle Shell setup for Engram, and configures rootless Docker. The installer removes the optional pi-web-access companion to reduce dependencies. Git and tmux are already installed by cloud-init. Reconnect to refresh PATH after setup, then run the smoke checks. To persist the Gentle AI telemetry opt-out after setup, use /gentle:telemetry disable in Gentle Shell.

```bash
agentic-install-tools
```

Reconnect and run the checks below.

```bash
git --version
pi --version
gentle-shell --version
engram version
codex --version
docker info --format '{{json .SecurityOptions}}'
docker run --rm hello-world
```

Enable device-code login in your ChatGPT security settings or have your workspace admin enable it. Run the commands below as developer and finish sign-in using the printed URL and one-time code.

```bash
codex login --device-auth
codex login status
```

Inside Gentle Shell, run /login for Pi and choose the OpenAI Codex account provider. If the browser cannot reach the remote callback, paste the final redirect URL or the displayed code back into Pi when prompted. Use HTTPS and interactive authentication for Git. Keep authentication tokens and Tailscale enrollment material out of repository files, user data, and Terraform inputs. [Codex authentication](https://developers.openai.com/codex/auth), [Pi login on remote hosts](https://docs.pi.dev/latest/subscriptions), [Gentle Shell 5.3.0](https://github.com/Gentleman-Programming/gentle-shell/tree/v5.3.0)

Installation references include [Ubuntu SSM Agent](https://docs.aws.amazon.com/systems-manager/latest/userguide/agent-install-ubuntu-64-snap.html), [Docker Engine for Ubuntu](https://docs.docker.com/engine/install/ubuntu/), [Rootless Docker](https://docs.docker.com/engine/security/rootless/), [Tailscale packages for Ubuntu](https://pkgs.tailscale.com/stable/#ubuntu-noble), [Node 22.24.0](https://nodejs.org/en/download/archive/v22.24.0), and [Codex CLI](https://github.com/openai/codex#quickstart).

## 5. Operate the workstation

Use tmux so the same session can be reattached from desktop and mobile. Run /gentle:doctor in Gentle Shell to review tool and memory setup.

```bash
tmux new-session -A -s work
mkdir -p ~/projects
cd ~/projects
gentle-shell
```

Test a manual EC2 stop/start and confirm the tailnet device identity, project files, and Docker remain available. Set schedule.enabled to true once ready, review a new plan, and apply it. Check the next triggers in EventBridge Scheduler and InvocationAttemptCount and InvocationDroppedCount in CloudWatch. Save work before the scheduled stop. To keep a job running outside scheduled hours, disable scheduling through Terraform before the next stop. [Scheduler cron and time zones](https://docs.aws.amazon.com/scheduler/latest/UserGuide/schedule-types.html)

## Update scripts on an existing instance

Terraform uses the embedded cloud-init scripts on first launch and leaves the existing instance's user data alone during later script-only changes. For an in-place tool update, connect through Session Manager. Copy the reviewed contents of modules/workstation/scripts/install-tools.sh into a temporary file on the host, run bash -n on that file, then use sudo install -o root -g root -m 0755 to install it as /usr/local/bin/agentic-install-tools. Re-run agentic-install-tools as developer. To adopt a changed first-boot host configuration, back up the workspace and review an explicit replacement plan using terraform plan -replace=module.workstation.aws_instance.this.
## Recovery and teardown

- If Session Manager is unavailable, inspect EC2 status and system logs, the instance profile, and outbound HTTPS routing.
- If cloud-init failed, read /var/log/cloud-init-output.log through Session Manager. After fixing the cause, rerun sudo agentic-bootstrap-host us-east-1 using the stack region.
- If systemctl --user cannot connect from Tailscale SSH, set XDG_RUNTIME_DIR to /run/user/$(id -u) and DBUS_SESSION_BUS_ADDRESS to unix:path=$XDG_RUNTIME_DIR/bus. Verify that linger is enabled for developer through Session Manager.
- Before replacement or teardown, push repositories and back up local artifacts and Engram data. Review terraform plan -destroy before using terraform destroy. The root volume is deleted with the instance. Remove the retired device from the tailnet and review any separately retained snapshots and state.
