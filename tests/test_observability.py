from prometheus_client import REGISTRY


def sample(name, **labels):
    return REGISTRY.get_sample_value(name, labels) or 0.0


def test_metrics_endpoint_exposes_prometheus_format(client):
    r = client.get("/metrics")
    assert r.status_code == 200
    assert r.headers["content-type"].startswith("text/plain")
    assert "http_requests_total" in r.text
    assert "expense_api_build_info" in r.text


def test_requests_are_counted_by_route_template_not_raw_path(client):
    labels = {"method": "GET", "route": "/expenses/{expense_id}", "status": "404"}
    before = sample("http_requests_total", **labels)

    client.get("/expenses/4711")
    client.get("/expenses/4712")

    # Beide IDs landen in derselben Zeitreihe: keine Cardinality Explosion.
    assert sample("http_requests_total", **labels) == before + 2
    assert sample("http_requests_total", method="GET", route="/expenses/4711", status="404") == 0


def test_metrics_endpoint_does_not_count_itself(client):
    before = sample("http_requests_total", method="GET", route="/metrics", status="200")
    client.get("/metrics")
    assert sample("http_requests_total", method="GET", route="/metrics", status="200") == before


def test_latency_is_recorded(client):
    labels = {"method": "GET", "route": "/health"}
    before = sample("http_request_duration_seconds_count", **labels)
    client.get("/health")
    assert sample("http_request_duration_seconds_count", **labels) == before + 1


def test_business_metric_counts_created_expenses(client):
    before = sample("expenses_created_total")
    expense = {"category": "a", "spent_on": "2026-12-05"}
    client.post("/expenses", json={**expense, "amount": "1.00"})
    client.post("/expenses", json={**expense, "amount": "-1"})  # 422, zählt nicht
    assert sample("expenses_created_total") == before + 1


def test_request_id_is_generated_or_passed_through(client):
    generated = client.get("/health").headers["x-request-id"]
    assert len(generated) == 32

    passed = client.get("/health", headers={"X-Request-ID": "abc-123"}).headers["x-request-id"]
    assert passed == "abc-123"


def test_requests_are_logged_as_json(client, capsys):
    import json

    client.get("/expenses/999", headers={"X-Request-ID": "log-test"})
    out = capsys.readouterr().out
    lines = [json.loads(line) for line in out.splitlines() if line.startswith("{")]
    entry = next(e for e in lines if e.get("request_id") == "log-test")
    assert entry["route"] == "/expenses/{expense_id}"
    assert entry["status"] == 404
    assert entry["level"] == "INFO"
    assert isinstance(entry["duration_ms"], float)


def test_uvicorn_logs_are_json(client, capsys):
    import json
    import logging

    logging.getLogger("uvicorn.error").info("Started server process [%d]", 42)
    line = capsys.readouterr().out.strip().splitlines()[-1]
    entry = json.loads(line)
    assert entry["logger"] == "uvicorn.error"
    assert entry["msg"] == "Started server process [42]"
