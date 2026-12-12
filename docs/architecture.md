# Architecture

```mermaid
flowchart LR
    Client["Desktop or mobile"] --> Tailnet["Private Tailscale tailnet"]
    Tailnet <-->|"Overlay SSH"| Host
    Admin["AWS operator"] --> SSM["Session Manager"]
    Host -->|"Outbound SSM connection"| SSM
    subgraph VPC["VPC · single subnet"]
        Host["Ubuntu EC2 · zero security group ingress"]
        Host --- Disk[("Encrypted gp3")]
    end
    Schedule["EventBridge Scheduler"] -->|"StartInstances / StopInstances"| Host
    Host -->|"EC2 metrics"| Alarms["CloudWatch alarms"]
    Schedule -->|"Dropped invocations metric"| Alarms
    Alarms --> SNS["SNS email"]
    Budget["AWS Budgets"] --> Email["Cost alert email"]
```

## Network and identity

The instance has an automatically assigned public IPv4 and a route through an internet gateway for outbound traffic. Its security group has no ingress. Egress allows TCP 80/443 for packages, AWS endpoints, model providers, and Git over HTTPS, plus UDP 3478 for Tailscale STUN. Tailscale may relay connections over HTTPS. This design avoids recurring NAT gateway and interface endpoint costs. [Tailscale firewall guidance](https://tailscale.com/docs/reference/faq/firewall-ports)

The system OpenSSH units are masked. Tailscale SSH serves only the tailnet and checks both the network grant and the SSH rule. The tagged device grants access to one unprivileged local account. Session Manager works independently of tailnet enrollment. [Tailscale SSH](https://tailscale.com/docs/features/tailscale-ssh), [Session Manager access control](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-getting-started-restrict-access.html)

The EC2 instance role uses AWS's Session Manager-only permissions for agent registration and messaging channels. IMDSv2 is required with hop limit 1, and a persistent firewall rule permits access to the metadata endpoint only from root-owned processes. The developer account has no sudo or Docker group membership and runs rootless Docker. Gentle Shell subagents share this account and can reach its projects, credentials, and memory. Use separate stacks for users or workloads requiring separate trust boundaries. [SSM instance profile](https://docs.aws.amazon.com/systems-manager/latest/userguide/getting-started-create-iam-instance-profile.html), [IMDS firewall guidance](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/instance-metadata-limiting-access.html), [Rootless Docker](https://docs.docker.com/engine/security/rootless/)

The Scheduler role can only start and stop this instance. Its trust policy binds it to this AWS account and the stack's schedule group. Give Terraform and Session Manager operators distinct federated permission sets. Scope provisioning-time iam:PassRole to the stack's roles and their service principals. [Scheduler role trust](https://docs.aws.amazon.com/scheduler/latest/UserGuide/cross-service-confused-deputy-prevention.html)

## Data and lifecycle

The encrypted root volume holds source trees, agent sessions, Engram, Docker data, and local credentials. The volume and Tailscale identity survive stop/start. Processes, detached tmux sessions, and active agent jobs end on stop. Replacement and destroy delete the volume. Back up data you need and handle snapshots containing home directories as sensitive.

The AWS provider, Node, Pi, Gentle Shell, and Codex versions are pinned. Terraform requires a regional Canonical AMI pin so image replacement is explicit. Ubuntu, Docker, and Tailscale packages follow signed APT repositories, and Gentle Shell resolves and installs its companion packages and Engram during setup. [Canonical AMIs](https://ubuntu.com/aws/docs/aws-how-to/instances/find-ubuntu-images/), [Gentle Shell release](https://github.com/Gentleman-Programming/gentle-shell/releases/tag/v5.3.0)

## Module boundaries

| Module | Responsibility |
| --- | --- |
| network | VPC, subnet, internet gateway, route table, and workstation security group |
| workstation | AMI selection, instance profile, EC2, encrypted storage, and cloud-init |
| operations | Optional start/stop schedules, CloudWatch alarms, SNS, and AWS Budget |

CloudWatch watches status checks, sustained CPU utilization, and dropped scheduler invocations when scheduling is enabled. Missing metrics during expected shutdowns are treated as non-breaching. AWS Budget emails depend on billing data and forecast availability. [Scheduler metrics](https://docs.aws.amazon.com/scheduler/latest/UserGuide/monitoring-cloudwatch.html), [AWS Budgets](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-managing-costs.html)
