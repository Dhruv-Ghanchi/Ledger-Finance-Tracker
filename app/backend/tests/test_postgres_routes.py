from conftest import run_async


def test_entry_crud_and_user_scoping(client):
    create = run_async(
        client.post(
            "/api/entries",
            json={
                "date": "2025-03-04",
                "amount": 12.34,
                "type": "expense",
                "scope": "personal",
                "category": "Food",
                "note": "Lunch",
            },
        )
    )
    assert create.status_code == 200
    entry = create.json()
    assert entry["amount"] == 12.34
    assert entry["date"] == "2025-03-04"

    listed = run_async(client.get("/api/entries?year=2025&month=3"))
    assert listed.status_code == 200
    assert [item["id"] for item in listed.json()] == [entry["id"]]

    updated = run_async(
        client.put(f"/api/entries/{entry['id']}", json={"amount": 15.75})
    )
    assert updated.status_code == 200
    assert updated.json()["amount"] == 15.75

    deleted = run_async(client.delete(f"/api/entries/{entry['id']}"))
    assert deleted.status_code == 200
    assert run_async(client.get("/api/entries")).json() == []


def test_entry_amount_rejects_sub_cent_values(client):
    response = run_async(
        client.post(
            "/api/entries",
            json={
                "date": "2025-03-04",
                "amount": 1.001,
                "type": "expense",
                "scope": "personal",
                "category": "Food",
            },
        )
    )
    assert response.status_code == 422
    assert run_async(client.get("/api/entries")).json() == []


def test_entry_limit_returns_most_recent_matching_rows(client):
    for day in ("2025-03-01", "2025-03-03", "2025-03-02"):
        response = run_async(
            client.post(
                "/api/entries",
                json={
                    "date": day,
                    "amount": 1.0,
                    "type": "expense",
                    "scope": "personal",
                    "category": "Test",
                },
            )
        )
        assert response.status_code == 200

    limited = run_async(client.get("/api/entries?fy_start=2024&limit=2"))

    assert limited.status_code == 200
    assert [entry["date"] for entry in limited.json()] == [
        "2025-03-03",
        "2025-03-02",
    ]


def test_monthly_summary_sums_personal_and_business_entries(client):
    for scope, amount, kind in (
        ("personal", 100.25, "income"),
        ("personal", 40.10, "expense"),
        ("business", 200.00, "income"),
    ):
        response = run_async(
            client.post(
                "/api/entries",
                json={
                    "date": "2025-06-15",
                    "amount": amount,
                    "type": kind,
                    "scope": scope,
                    "category": "Test",
                },
            )
        )
        assert response.status_code == 200

    summary = run_async(client.get("/api/summary/monthly?year=2025&month=6"))
    assert summary.status_code == 200
    result = summary.json()
    assert result["personal"]["income"] == 100.25
    assert result["personal"]["expense"] == 40.10
    assert result["business"]["income"] == 200.00
    assert result["totals"]["net"] == 260.15


def test_monthly_summary_adds_cents_without_float_drift(client):
    for amount in (0.10, 0.20):
        response = run_async(
            client.post(
                "/api/entries",
                json={
                    "date": "2025-06-15",
                    "amount": amount,
                    "type": "expense",
                    "scope": "personal",
                    "category": "Test",
                },
            )
        )
        assert response.status_code == 200
    summary = run_async(client.get("/api/summary/monthly?year=2025&month=6"))
    assert summary.json()["personal"]["expense"] == 0.3


def test_debt_settlement_and_matching_entry_are_atomic(client):
    created = run_async(
        client.post(
            "/api/debts",
            json={
                "person_name": "Avery",
                "amount": 75.5,
                "type": "to_pay",
                "expected_date": "2025-07-01",
                "note": "Shared meal",
            },
        )
    )
    assert created.status_code == 200

    settled = run_async(
        client.post(
            f"/api/debts/{created.json()['id']}/settle",
            json={
                "generate_entry": True,
                "scope": "personal",
                "category": "Food",
            },
        )
    )
    assert settled.status_code == 200
    assert settled.json()["debt"]["status"] == "settled"
    assert settled.json()["entry"]["amount"] == 75.5
    assert settled.json()["entry"]["type"] == "expense"

    entries = run_async(client.get("/api/entries"))
    assert len(entries.json()) == 1
    assert entries.json()[0]["id"] == settled.json()["entry"]["id"]


def test_duplicate_category_returns_conflict_style_response(client):
    first = run_async(
        client.post("/api/categories", json={"name": "Coffee", "type": "expense"})
    )
    second = run_async(
        client.post("/api/categories", json={"name": "Coffee", "type": "expense"})
    )
    assert first.status_code == 200
    assert second.status_code == 400
