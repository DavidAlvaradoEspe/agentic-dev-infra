# Agentic Dev Infra

A Terraform project for one AWS workstation running Gentle Shell, Pi, Engram, Docker, Git, and Codex. Use AWS Systems Manager Session Manager for administration and Tailscale SSH from desktop and mobile for daily development.

| Default | Setting |
| --- | --- |
| Region | us-east-1 |
| Workstation | Ubuntu 24.04 LTS x86-64, t3a.large with 2 vCPUs and 8 GiB RAM |
| Storage | 50 GiB encrypted gp3 |
| Schedule | Opt-in weekdays, 08:00–18:00 in America/Guayaquil |
| Alerts | CloudWatch health and CPU alarms, plus a $35 monthly AWS Budget |

- [Deployment and operations](docs/deployment.md)
- [Architecture and security](docs/architecture.md)
- [Estimated AWS costs](docs/costs.md)

## Validate locally

Run from the project root with Terraform 1.10 or later in the 1.x series. CI uses Terraform 1.17.3. These checks download the locked AWS provider and require no AWS credentials.

```sh
terraform fmt -check -recursive
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
```

GitHub Actions runs these checks and Bash syntax checks on pull requests and pushes to main. Follow the deployment guide to review an AWS plan when ready.
