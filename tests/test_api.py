def add(client, amount, category, spent_on, description=""):
    r = client.post(
        "/expenses",
        json={
            "amount": amount,
            "category": category,
            "spent_on": spent_on,
            "description": description,
        },
    )
    assert r.status_code == 201, r.text
    return r.json()


def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["database"] == "ok"
    assert "version" in body


def test_create_and_get_expense(client):
    created = add(client, "12.5", "Lebensmittel ", "2026-11-03", "Wocheneinkauf")
    assert created["amount"] == "12.50"
    assert created["category"] == "lebensmittel"

    r = client.get(f"/expenses/{created['id']}")
    assert r.status_code == 200
    assert r.json() == created


def test_get_missing_expense_returns_404(client):
    assert client.get("/expenses/999").status_code == 404


def test_rejects_invalid_amounts(client):
    base = {"category": "x", "spent_on": "2026-11-01"}
    for amount in ["0", "-5", "1.999"]:
        r = client.post("/expenses", json={**base, "amount": amount})
        assert r.status_code == 422, amount


def test_list_filters_by_month(client):
    add(client, "1", "a", "2026-10-31")
    add(client, "2", "a", "2026-11-01")
    add(client, "3", "a", "2026-11-30")
    add(client, "4", "a", "2026-12-01")

    r = client.get("/expenses", params={"month": "2026-11"})
    assert [e["amount"] for e in r.json()] == ["2.00", "3.00"]
    assert len(client.get("/expenses").json()) == 4


def test_summary_is_exact(client):
    # Der Klassiker: mit float wäre 0.1 + 0.2 = 0.30000000000000004
    add(client, "0.10", "kaffee", "2026-11-02")
    add(client, "0.20", "kaffee", "2026-11-05")
    add(client, "40.00", "bahn", "2026-11-10")
    add(client, "99.00", "bahn", "2026-12-01")  # anderer Monat

    r = client.get("/expenses/summary", params={"month": "2026-11"})
    assert r.status_code == 200
    assert r.json() == {
        "month": "2026-11",
        "total": "40.30",
        "by_category": {"bahn": "40.00", "kaffee": "0.30"},
    }


def test_summary_for_december_and_empty_month(client):
    add(client, "5", "a", "2026-12-31")
    assert client.get("/expenses/summary", params={"month": "2026-12"}).json()["total"] == "5.00"
    assert client.get("/expenses/summary", params={"month": "2027-01"}).json()["total"] == "0.00"


def test_rejects_invalid_month(client):
    for month in ["2026-13", "2026-1", "november"]:
        assert client.get("/expenses", params={"month": month}).status_code == 422
