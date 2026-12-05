# expense-api

[![CI/CD](https://github.com/Konraddp/expense-api/actions/workflows/ci.yml/badge.svg)](https://github.com/Konraddp/expense-api/actions/workflows/ci.yml)

Small REST API for tracking expenses, built as a DevOps learning project:
app → container → CI/CD pipeline → automated deployment → infrastructure as code → monitoring.

## Run locally

```bash
uv sync
uv run uvicorn app.main:app --reload
# API docs: http://127.0.0.1:8000/docs
```

## Run with Docker (API + Postgres)

```bash
cp .env.example .env     # then change the password
docker compose up --build
curl http://127.0.0.1:8000/health
```

The image is a multi-stage build: dependencies are installed from `uv.lock` in a
build stage, the runtime image contains only the virtual environment and the app
code, runs as a non-root user and has a Docker `HEALTHCHECK` on `/health`.

## CI/CD pipeline

`.github/workflows/ci.yml` runs on every push and pull request:

1. **Lint & Test**: `ruff` and `pytest` against a real Postgres service container.
2. **Build, Smoke Test & Push**: builds the image natively on ARM, starts it and checks
   that `/health` reports the current commit, then pushes exactly that image to
   `ghcr.io/konraddp/expense-api` (tags `sha-<commit>` and `latest`). Pull requests build
   and test, but never push.

## Deployment (AWS)

```
git push ─► GitHub Actions ─► test ─► build + smoke test ─► ghcr.io
                                                   │
                         OIDC (no stored AWS keys) ▼
                    AWS SSM Run Command ─► EC2 (t4g.small, ARM)
                                           docker compose: api + postgres
```

- `infra/` (Terraform): EC2 instance in the default VPC, security group (HTTP only, no SSH port),
  instance role for SSM, GitHub OIDC provider and a deploy role that may only run
  `AWS-RunShellScript` on this one instance.
- `deploy/`: production compose file and the deploy script. The pipeline ships both to the
  server on every deployment, waits until all containers are healthy, checks that `/health`
  reports the new commit and rolls back to the previous image tag if not.
- The database password is generated on the server and never leaves it.

```bash
cd infra
export AWS_PROFILE=expense
terraform init
terraform plan
terraform apply
terraform output -raw github_setup | sh   # sets the GitHub variables
terraform destroy                         # removes everything again
```

## Observability

- **Metrics** at `/metrics` (Prometheus format): request count and latency per route template,
  status codes, a business metric (`expenses_created_total`) and the running version.
- **Structured logs**: one JSON line per request on stdout, with a request ID that is also returned
  in the `X-Request-ID` header.
- **Local monitoring stack**: Prometheus scrapes the API, Grafana shows a provisioned dashboard,
  alert rules cover API down, error rate above 5 % and p95 latency above 500 ms.

```bash
docker compose --profile monitoring up -d --build --wait
./scripts/traffic.sh            # generate some load
# Grafana:    http://127.0.0.1:3000  (dashboard "expense-api")
# Prometheus: http://127.0.0.1:9090/alerts
```

## Test and lint

```bash
uv run pytest
uv run ruff check .
uv run ruff format --check .
```

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Liveness + database check, returns running version |
| POST | `/expenses` | Create an expense |
| GET | `/expenses?month=YYYY-MM` | List expenses, optionally per month |
| GET | `/expenses/summary?month=YYYY-MM` | Totals per category |
| GET | `/expenses/{id}` | Single expense |

## Configuration

| Variable | Default | Meaning |
|---|---|---|
| `DATABASE_URL` | `sqlite:///./dev.db` | Any SQLAlchemy URL, e.g. Postgres |
| `APP_VERSION` | `dev` | Set by the pipeline to the Git commit |

## Live demo

Interactive API docs: http://13.63.35.105/docs
