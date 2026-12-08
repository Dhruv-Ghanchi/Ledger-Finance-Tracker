"""Regressions found by the 3-persona Postgres sandbox run (2026-12-07).

Each test pins a bug that the SQLite suite let through and real users would have hit.
"""
import json
from uuid import uuid4

from sqlalchemy import func, select
from starlette.requests import Request

import app.core.email as email_mod
import app.payments.routes as payment_routes
from app.auth.firebase import CurrentUser, get_current_user
from app.core.db import db
from app.core.models import CategoryRecord, PaymentRecord, SubscriptionRecord, UserRecord
from conftest import run_async
from main import app


def test_first_sync_creates_user_and_preset_categories(unauth_client):
    """Every new sign-up 500'd on Postgres: categories were flushed before the user row."""
    uid = f"new-{uuid4().hex[:8]}"
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(uid=uid, email="new@example.com")
    try:
        r = run_async(unauth_client.post("/api/users/sync", json={"name": "New User"}))
        assert r.status_code == 200, r.text

        async def counts():
            async with db.session() as s:
                return (
                    await s.scalar(select(func.count()).select_from(UserRecord).where(UserRecord.firebase_uid == uid)),
                    await s.scalar(select(func.count()).select_from(CategoryRecord).where(CategoryRecord.user_id == uid)),
                )
        users, cats = run_async(counts())
        assert users == 1 and cats > 0
    finally:
        app.dependency_overrides.clear()


def test_oversize_profile_fields_are_422_not_500(client):
    r = run_async(client.put("/api/users/profile", json={"name": "N" * 300}))
    assert r.status_code == 422
    r = run_async(client.put("/api/users/profile", json={"phone": "9" * 60}))
    assert r.status_code == 422


def test_entry_field_limits_are_422(client):
    good = {"date": "2026-12-01", "amount": 10, "type": "expense", "scope": "personal", "category": "Food", "note": ""}
    for patch in ({"category": ""}, {"category": "C" * 200}, {"note": "n" * 600}, {"date": "0001-01-01"}):
        r = run_async(client.post("/api/entries", json={**good, **patch}))
        assert r.status_code == 422, (patch, r.status_code)


def test_category_validation_and_case_insensitive_duplicates(client):
    assert run_async(client.post("/api/categories", json={"name": "Chai", "type": "expense"})).status_code == 200
    assert run_async(client.post("/api/categories", json={"name": " chai ", "type": "expense"})).status_code == 400
    assert run_async(client.post("/api/categories", json={"name": "X", "type": "banana"})).status_code == 422
    assert run_async(client.post("/api/categories", json={"name": "   ", "type": "expense"})).status_code == 422
    assert run_async(client.post("/api/categories", json={"name": "Z" * 200, "type": "expense"})).status_code == 422


def test_debt_validation_and_settle_requires_category(client):
    base = {"person_name": "Kiran", "type": "to_collect", "amount": 100, "expected_date": "2026-12-01", "note": ""}
    assert run_async(client.post("/api/debts", json={**base, "person_name": "  "})).status_code == 422
    assert run_async(client.post("/api/debts", json={**base, "person_name": "P" * 300})).status_code == 422
    debt = run_async(client.post("/api/debts", json=base)).json()
    # category omitted entirely: the old field validator never ran and the insert 500'd
    r = run_async(client.post(f"/api/debts/{debt['id']}/settle", json={"generate_entry": True}))
    assert r.status_code == 422


def test_export_email_rejects_invalid_address(client):
    r = run_async(client.get("/api/export/email/pdf", params={"email": "not-an-email\r\nBcc: evil@x.test"}))
    assert r.status_code == 422


def test_email_attachment_is_not_double_base64(monkeypatch):
    """Emailed exports arrived as base64 text inside a base64 MIME part (unopenable)."""
    sent = []

    class FakeSMTP:
        def __init__(self, *a, **k): pass
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def ehlo(self): pass
        def starttls(self): pass
        def login(self, *a): pass
        def send_message(self, msg): sent.append(msg)

    monkeypatch.setattr(email_mod.smtplib, "SMTP", FakeSMTP)
    payload = b"%PDF-1.4 fake pdf bytes"
    email_mod._send_sync("s", "a@example.com", "body", None, [("x.pdf", payload, "application/pdf")])
    parts = [p for p in sent[0].walk() if p.get_filename() == "x.pdf"]
    assert parts and parts[0].get_payload(decode=True) == payload


def test_subscription_charged_reads_payment_entity(monkeypatch):
    """Razorpay puts the charge in payload.payment.entity (amount in paise)."""
    async def seed():
        async with db.session() as session:
            session.add(UserRecord(firebase_uid="user-c", email="c@example.com", plan="trial"))
            await session.flush()
            session.add(SubscriptionRecord(id=str(uuid4()), user_id="user-c", razorpay_subscription_id="sub-c",
                                           plan="monthly", status="created"))
            await session.commit()
    run_async(seed())
    monkeypatch.setattr(payment_routes, "verify_webhook_signature", lambda body, sig: None)

    def fire(event, payload):
        body = json.dumps({"event": event, "payload": payload}).encode()

        async def receive():
            return {"type": "http.request", "body": body, "more_body": False}
        return run_async(payment_routes.razorpay_webhook(Request({"type": "http", "method": "POST", "headers": []}, receive), "sig"))

    sub = {"id": "sub-c", "status": "active", "current_start": 1767225600, "current_end": 1769904000}
    pay = {"id": "pay-c", "amount": 9900, "status": "captured"}
    fire("subscription.charged", {"subscription": {"entity": sub}, "payment": {"entity": pay}})
    fire("payment.captured", {"payment": {"entity": pay}})  # must not blank the plan

    async def check():
        async with db.session() as s:
            return (await s.scalars(select(PaymentRecord).where(PaymentRecord.razorpay_payment_id == "pay-c"))).all()
    rows = run_async(check())
    assert len(rows) == 1 and rows[0].amount == 9900 and rows[0].plan == "monthly"
