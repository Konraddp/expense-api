# expense-api

[![CI/CD](https://github.com/Konraddp/expense-api/actions/workflows/ci.yml/badge.svg)](https://github.com/Konraddp/expense-api/actions/workflows/ci.yml)

A small REST API for tracking expenses, and the full delivery chain around it: tests, container
image, CI/CD pipeline, infrastructure as code on AWS, automated deployment with rollback, and
monitoring.

I built it to learn DevOps practices hands-on. The application is deliberately simple, so the
focus stays on how code gets from a commit to a running, observable service, and on the
decisions and trade-offs along the way.

![Grafana dashboard](docs/dashboard.png)

## Contents

- [Architecture](#architecture)
- [Quick start](#quick-start)
- [CI/CD pipeline](#cicd-pipeline)
- [Infrastructure and deployment](#infrastructure-and-deployment)
- [Observability](#observability)
- [Security decisions](#security-decisions)
- [Cost control](#cost-control)
- [Lessons learned](#lessons-learned)
- [Known limitations and roadmap](#known-limitations-and-roadmap)
- [Reference](#reference)

## Architecture

```mermaid
flowchart LR
    dev[git push / pull request] --> test

    subgraph gha[GitHub Actions]
        test[Lint & Test<br/>ruff, pytest vs. Postgres] --> build[Build image<br/>+ smoke test]
        build -->|main only| push[Push to ghcr.io]
        push --> deploy[Deploy job]
    end

    deploy -->|OIDC, no stored keys| role[IAM deploy role]
    role -->|SSM Run Command| ec2

    subgraph aws[AWS eu-north-1, built with Terraform]
        ec2[EC2 t4g.small, ARM<br/>docker compose: api + postgres]
    end

    ec2 -->|pulls image| ghcr[(ghcr.io)]
    prom[Prometheus + Grafana<br/>local] -.->|scrapes /metrics on internal port 9100| api[expense-api]
```

| Layer | Tools |
|---|---|
| Application | Python 3.13, FastAPI, SQLAlchemy 2, PostgreSQL 17 |
| Dependencies | uv with a lockfile (`uv.lock`) for reproducible installs |
| Quality | pytest (unit + API tests, also against Postgres), ruff (lint + format) |
| Container | Multi-stage Dockerfile, non-root user, health check |
| CI/CD | GitHub Actions, GitHub Container Registry, Dependabot, branch protection |
| Infrastructure | Terraform, AWS EC2 (Graviton), IAM, Systems Manager, OIDC |
| Observability | Prometheus metrics, structured JSON logs, Grafana, alert rules |

## Quick start

**Run the tests and the API locally** (needs [uv](https://docs.astral.sh/uv/)):

```bash
uv sync
uv run pytest
uv run uvicorn app.main:app --reload     # API docs: http://127.0.0.1:8000/docs
```

**Run API + Postgres + monitoring in Docker:**

```bash
cp .env.example .env                     # then set real passwords
docker compose --profile monitoring up -d --build --wait
./scripts/traffic.sh                     # generate some load for the dashboard
```

| Service | URL |
|---|---|
| API docs | http://127.0.0.1:8000/docs |
| Grafana | http://127.0.0.1:3000 (dashboard "expense-api") |
| Prometheus alerts | http://127.0.0.1:9090/alerts |

`docker compose up` without `--profile monitoring` starts only the API and Postgres.

## CI/CD pipeline

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every push and pull request.

| Job | What it does | Pull request | Push to `main` |
|---|---|---|---|
| **Lint & Test** | `uv sync --locked`, ruff, pytest against a Postgres service container | ✓ | ✓ |
| **Terraform Checks** | `terraform fmt -check` and `terraform validate` on `infra/`, no AWS credentials needed | ✓ | ✓ |
| **Build, Smoke Test & Push Image** | Builds the image natively on ARM, starts it, checks that `/health` reports the current commit, then pushes exactly that image | build + test only | ✓ push to ghcr.io |
| **Deploy to AWS** | Assumes an AWS role via OIDC and deploys through SSM (see below) | skipped | ✓ if infrastructure exists |

Design choices:

- **Test against the real database.** Locally the tests use SQLite for speed; the pipeline runs
  the same tests against Postgres, because the two differ in details. Only `DATABASE_URL` changes.
- **Smoke test the image, not just the code.** Green unit tests do not prove that the container
  starts. The pipeline runs the built image and checks its `/health` endpoint before pushing.
- **Build once, deploy many.** The image that passed the smoke test is the one that is pushed and
  deployed. It is tagged `sha-<commit>`, and `/health` reports the commit it was built from, so
  every running container can be traced back to its source. Rolling back means deploying an
  older tag.
- **Least privilege.** The workflow has read-only permissions by default. Only the build job may
  write packages, only the deploy job may request an OIDC token. Pull requests never push or deploy.
- **Actions pinned to commit SHAs.** Third-party actions run with repository permissions. A tag
  like `v7` can be moved to different code later, a commit SHA cannot. The version stays visible
  as a comment, and Dependabot updates SHA and comment together.

`main` is protected by a ruleset: changes only via pull request, both checks must pass and the
branch must be up to date. **Dependabot** opens grouped update PRs for Python packages, actions,
the Docker base image and the Terraform provider. Updates are reviewed, not merged blindly: a
proposed jump to Python 3.15 in the image was declined ([#9](../../pull/9)) because tests run
on 3.13; Python upgrades should change image, `.python-version` and CI together.

## Infrastructure and deployment

Everything on AWS is defined in [`infra/`](infra/) with Terraform (10 resources):

- EC2 `t4g.small` (ARM/Graviton, matches the image built in CI) with Amazon Linux 2023 in the
  default VPC, 10 GB encrypted gp3 volume, IMDSv2 enforced
- Security group: inbound HTTP only, **no SSH port**
- Instance role that only allows the SSM agent to connect
- GitHub OIDC provider and a deploy role that may run `AWS-RunShellScript` on this one instance
  and nothing else

A deployment ([`deploy/`](deploy/)) works like this:

1. The deploy job logs in to AWS via OIDC: GitHub issues a short-lived token, AWS checks it
   against the role's trust policy. No AWS keys are stored in GitHub.
2. It sends the production compose file and the deploy script to the server via SSM Run Command.
3. On the server, `docker compose up --wait` replaces the API container and waits until all
   containers are healthy. The database volume is kept, so data survives deployments.
4. The script checks that `/health` reports the expected commit. If the new version does not
   become healthy, it **rolls back** to the previous image tag.
5. The pipeline finally checks the public endpoint.

```bash
cd infra
export AWS_PROFILE=expense
terraform init
terraform plan -out=tfplan && terraform apply tfplan     # review the plan first
terraform output -raw github_setup | sh                   # set the GitHub variables
terraform plan -destroy -out=destroy.tfplan && terraform apply destroy.tfplan
```

The deploy job only runs when the GitHub variables exist, so the pipeline stays green while
the infrastructure is torn down.

## Observability

- **Metrics** at `/metrics` on a separate internal port (9100): requests and latency per route,
  status codes, a business metric (`expenses_created_total`) and the running version. Only the API
  port is published on the server, so metrics are not publicly reachable.
- **Structured logs**: one JSON line per request on stdout with method, route, status, duration
  and a request ID, which is also returned in the `X-Request-ID` header.
- **Dashboard and alerts as code**: Grafana data source and dashboard are provisioned from
  [`monitoring/`](monitoring/); Prometheus alert rules cover the API being down, more than 5 %
  server errors and p95 latency above 500 ms.

Design choices:

- **Route templates as labels.** `/expenses/4711` is counted as `/expenses/{expense_id}`. Using
  raw paths would create one time series per ID (cardinality explosion). For the same reason,
  the business metric has no label for the user-supplied category.
- **Percentiles instead of averages.** p95 shows how slow it is for the slowest 5 % of requests,
  which an average hides.
- **Alert on symptoms.** Alerts fire on what users notice (unreachable, errors, slow). Only 5xx
  responses count towards the error rate: a 404 is the client's problem, a 500 is ours.

## Security decisions

| Decision | Why |
|---|---|
| OIDC instead of AWS access keys in GitHub | Nothing long-lived to leak; the role's credentials expire after at most one hour |
| Trust policy bound to repo **ID** and environment | Prevents a newly created repo with the same name from assuming the role |
| SSM instead of SSH | No open port 22, no SSH keys to manage, every command is logged in AWS |
| Database password generated on the server | Never in Git, Terraform state or GitHub |
| IMDSv2 enforced | Protects the instance role credentials against SSRF |
| Non-root container, minimal runtime image | Smaller attack surface, no build tools in production |
| `aws login` locally instead of access keys | Short-lived credentials on the laptop as well |

## Cost control

The AWS account runs on the free plan with credits. Budgets only alert, they do not stop
anything, so costs are controlled by tearing infrastructure down: `terraform destroy` removes
all 10 resources, and `apply` recreates them in a few minutes. The design avoids resources that
cost money while idle, such as NAT gateways, load balancers or a managed Kubernetes control
plane. The monitoring stack runs locally for the same reason.

## Lessons learned

Things that did not work the first time, and what they taught me:

- **"Started" is not "ready".** Right after `docker compose up -d`, the API returned
  `Empty reply from server`: the container process was running, the app was not yet listening.
  This is why the image has a health check, compose waits with `--wait` and a deployment only
  counts as successful once `/health` reports the new version.
- **OIDC subject format changed.** The first deployment failed with
  `Not authorized to perform sts:AssumeRoleWithWebIdentity`. Repositories created after
  July 2026 use an immutable subject claim that contains the owner and repository IDs.
  I compared the actual claim (`gh api .../actions/oidc/customization/sub`) with the trust policy
  and updated it; `terraform plan` showed a single in-place change.
- **Expired local credentials.** `terraform plan` reported "No valid credential sources found".
  The cause was an expired `aws login` session, not the configuration.
- **A global `PYTHONPATH` broke an unrelated tool.** The AWS CLI crashed with
  `SRE module mismatch` because an old shell profile forced Python 3.10's standard library onto
  every Python program. The traceback showed paths from two Python versions. Per-project
  environments (uv) avoid this class of problem.
- **Green CI is not a merge decision.** Dependabot's Python 3.15 image PR would have passed the
  pipeline but shipped an untested runtime version.

## Known limitations and roadmap

This is a single-instance learning setup. Known gaps, each tracked as an issue:

- Plain HTTP, no TLS ([#3](../../issues/3))
- Alerts are visible in Prometheus but nobody is notified ([#4](../../issues/4))
- The database lives on the instance volume; replacing the instance loses data, no backups
  ([#5](../../issues/5))
- uvicorn's startup lines are not JSON yet ([#7](../../issues/7))
- One instance, no high availability; Terraform state is local (a team would use a remote
  backend with locking)

The AWS deployment is torn down when not needed. A live demo can be started on request.

## Reference

### Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Liveness + database check, returns running version |
| GET | `/metrics` | Prometheus metrics, **port 9100 only** (internal) |
| POST | `/expenses` | Create an expense |
| GET | `/expenses?month=YYYY-MM` | List expenses, optionally per month |
| GET | `/expenses/summary?month=YYYY-MM` | Totals per category |
| GET | `/expenses/{id}` | Single expense |

Amounts are stored as integer cents and returned as decimal strings (`"12.50"`), never as floats.

### Configuration

| Variable | Default | Meaning |
|---|---|---|
| `DATABASE_URL` | `sqlite:///./dev.db` | Any SQLAlchemy URL, e.g. Postgres |
| `APP_VERSION` | `dev` | Set by the pipeline to the Git commit |
| `METRICS_PORT` | `9100` | Internal port for `/metrics`; `0` disables it (used in tests) |

### Project structure

```
app/            FastAPI application, database model, metrics and logging
tests/          API and observability tests
Dockerfile      multi-stage image, non-root, health check
compose.yaml    local stack: api, postgres, optional prometheus + grafana
.github/        CI/CD workflow and Dependabot configuration
infra/          Terraform: EC2, security group, IAM, OIDC
deploy/         production compose file and deploy script with rollback
monitoring/     Prometheus config, alert rules, Grafana provisioning and dashboard
scripts/        traffic generator for the dashboard
```
