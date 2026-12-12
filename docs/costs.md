# Estimated monthly AWS costs

Illustrative USD estimate for Linux On-Demand in us-east-1 using published rates checked December 12, 2026. The estimate assumes one t3a.large, Standard CPU credits, 50 GiB gp3 at baseline performance, and one auto-assigned public IPv4 billed during uptime.

| Component | Rate | Light use, 80 h | Weekdays, 220 h | Always on, 730 h |
| --- | --- | ---: | ---: | ---: |
| t3a.large | $0.0752 per running hour | $6.02 | $16.54 | $54.90 |
| Public IPv4 | $0.005 per running hour | $0.40 | $1.10 | $3.65 |
| gp3 | $0.08 per GiB-month | $4.00 | $4.00 | $4.00 |
| CloudWatch | $0.10 per standard alarm metric-month before free tier | $0.20 | $0.30 | $0.20 |
| **Estimated total** | | **$10.62** | **$21.94** | **$62.75** |

Weekday use assumes 22 ten-hour days and includes the Scheduler alarm. Other scenarios assume manual power control. EBS and configured alarms continue to accrue charges when the instance stops. [EC2 T3 pricing](https://aws.amazon.com/ec2/instance-types/t3/), [Public IPv4 pricing](https://aws.amazon.com/vpc/pricing/), [EBS pricing](https://aws.amazon.com/ebs/pricing/), [CloudWatch pricing](https://aws.amazon.com/cloudwatch/pricing/)

The estimate assumes low SNS email volume, one monitoring budget, and about 44 Scheduler calls per weekday-use month before retries. Data transfer, snapshots, chargeable SNS delivery, additional resources, and tax can add to the bill. Tailscale plans and model subscriptions or API usage are separate. The $35 budget sends alerts. AWS continues billing for usage beyond that amount. Recalculate for your region and workload before applying. [EventBridge pricing](https://aws.amazon.com/eventbridge/pricing/), [SNS pricing](https://aws.amazon.com/sns/pricing/), [AWS Budgets pricing](https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/), [AWS Pricing Calculator](https://calculator.aws/)
