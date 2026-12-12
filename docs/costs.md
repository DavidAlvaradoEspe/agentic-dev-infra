# Estimated Monthly AWS Costs and Sizing

Illustrative USD estimates for Linux On-Demand in `us-east-1` (checked December 12, 2026) assuming one `t3a.large` with **Standard** CPU credits, 50 GiB encrypted `gp3` root volume at baseline IOPS/throughput, one auto-assigned public IPv4 billed during running hours, and CloudWatch alarms + EventBridge Scheduler (no NAT Gateway, no Load Balancer, no Lambda).

| Component | Published Rate | Weekdays 10 h (220 h/mo) | Default 09:00–00:00 Daily (456 h/mo) | Always On (730 h/mo) |
| --- | --- | ---: | ---: | ---: |
| `t3a.large` (2 vCPU, 8 GiB) | $0.0752 / running hour | $16.54 | $34.29 | $54.90 |
| Public IPv4 (while running) | $0.005 / running hour | $1.10 | $2.28 | $3.65 |
| EBS `gp3` (50 GiB encrypted) | $0.08 / GiB-month | $4.00 | $4.00 | $4.00 |
| CloudWatch standard alarms | $0.10 / alarm metric-month (before free tier) | $0.30 | $0.30 | $0.20 |
| EventBridge Scheduler | Free tier covers ~30–31 startup invocations/mo | $0.00 | $0.00 | $0.00 |
| **Estimated AWS subtotal** | | **$21.94** | **$40.87** | **$62.75** |

> [!IMPORTANT]
> **Workload safety over scheduled cost savings:** Because automatic graceful shutdown (`graceful_shutdown_enabled`) defaults to `false` until Gentle Shell supports complete RPC/subagent status and task admission control, an instance left running overnight incurs **Always On** compute and public IPv4 charges (~$62.75/month on `t3a.large`) unless you stop it manually (`sudo agentic-schedule shutdown-now` or `aws ec2 stop-instances`). Increase `monthly_budget` (default `$35`) if you expect 15 h/day or 24/7 operation.

## Costs That Continue While EC2 Is Stopped

Stopping EC2 halts per-hour compute and auto-assigned public IPv4 charges, but the following resources **continue billing** while stopped:
- **Encrypted EBS `gp3` root volume** ($0.08/GiB-month → $4.00/month for 50 GiB, or $8.00/month for 100 GiB).
- **CloudWatch metric alarms** ($0.10/alarm-month beyond free tier).
- **EBS snapshots** (if you take manual backups; billed per stored GiB-month).
- **AWS Budgets / SNS** (minimal; first two AWS Budgets are free, SNS email free tier covers low alert volume).

## CPU Credits and Concurrent Agent Workload Sizing

- **CPU credits (`credit_mode = "standard"`):** Standard mode prevents unexpected T-instance surplus CPU credit charges (`$0.05/vCPU-hour`) during long builds or test runs, throttling instead of billing extra. Switch to `unlimited` or a non-burstable instance (such as `m7a.large` or `c7a.large`) if sustained builds throttle.
- **Sizing by concurrency:**
  - **1–2 active agents + light Docker (`t3a.large`, 2 vCPU / 8 GiB RAM, 50 GiB gp3):** Suitable default for interactive coding, Pi/Gentle Shell, Codex, and periodic CodeRabbit CLI reviews.
  - **3–5 concurrent agents / parallel Git worktrees + container tests (`t3a.xlarge`, 4 vCPU / 16 GiB RAM, 80–100 GiB gp3):** Recommended when running multiple parallel subagents, TypeScript/Rust builds, or multiple Docker Compose stacks simultaneously (~$0.1504/hr compute).
  - **Sustained heavy compilation (`m7a.large` / `m7a.xlarge`):** Eliminates CPU credit exhaustion entirely at a higher hourly rate.
- **External subscriptions:** Tailscale plans, ChatGPT/Codex subscriptions, and CodeRabbit plans are billed separately from AWS.

Adjust `instance_type` and `root_volume_gib` in `terraform.tfvars` and recalculate for your region with the [AWS Pricing Calculator](https://calculator.aws/).
