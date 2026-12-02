# expense-api

Small REST API for tracking expenses, built as a DevOps learning project:
app → container → CI/CD pipeline → automated deployment → infrastructure as code → monitoring.

## Run locally

```bash
uv sync
uv run uvicorn app.main:app --reload
# API docs: http://127.0.0.1:8000/docs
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
