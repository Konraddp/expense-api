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
