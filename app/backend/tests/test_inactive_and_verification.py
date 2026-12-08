"""Inactive-account warning/deletion rules and the email-verification gate."""
import uuid
from datetime import date, datetime, timedelta, timezone
from unittest.mock import patch

import httpx
import pytest

import deactivate_inactive_users as job
from app.auth import firebase as fb
from app.auth.firebase import CurrentUser, get_current_user
from app.core.db import db
from app.core.models import PaymentRecord, UserRecord
from main import app
from tests.conftest import run_async

NOW = datetime(2026, 12, 9, 12, 0, tzinfo=timezone.utc)


def _cand(days_idle, warned_days_ago=None, **kw):
    base = dict(
        uid="u", email="a@b.c", name="A", plan="trial", subscription_status="trial",
        subscription_expiry=None, last_seen=NOW - timedelta(days=days_idle),
        warned_at=None if warned_days_ago is None else NOW - timedelta(days=warned_days_ago),
        has_paid=False,
    )
    base.update(kw)
    return job.Candidate(**base)


@pytest.mark.parametrize(
    "cand,expected",
    [
        (_cand(10), "active"),
        (_cand(76), "warn"),
        (_cand(200), "warn"),  # never warned -> warn first, never straight to delete
        (_cand(85, warned_days_ago=9), "wait"),
        (_cand(90, warned_days_ago=14), "delete"),
        (_cand(100, warned_days_ago=3), "wait"),  # less than 14 days' notice
        (_cand(80, warned_days_ago=90), "warn"),  # old warning predates latest activity
        (_cand(300, plan="lifetime"), "exempt"),
        (_cand(300, plan="monthly"), "exempt"),
        (_cand(300, has_paid=True, warned_days_ago=30), "exempt"),
        (_cand(300, subscription_status="cancelled", subscription_expiry=NOW + timedelta(days=5)), "exempt"),
        (_cand(300, subscription_status="cancelled", subscription_expiry=NOW - timedelta(days=5)), "warn"),
    ],
)
def test_decide(cand, expected):
    assert job.decide(cand, NOW) == expected


def test_deletion_date_gives_full_notice():
    assert job.deletion_date(_cand(76), NOW) == (NOW + timedelta(days=14)).date()
    assert job.deletion_date(_cand(200), NOW) == (NOW + timedelta(days=14)).date()


async def _add_user(uid, days_idle, plan="trial", warned_days_ago=None, email="x@example.com"):
    seen = NOW - timedelta(days=days_idle)
    async with db.session() as s:
        s.add(UserRecord(
            firebase_uid=uid, email=email, plan=plan, subscription_status=plan,
            created_at=seen, last_active=seen,
            inactivity_warned_at=None if warned_days_ago is None else NOW - timedelta(days=warned_days_ago),
        ))
        await s.commit()


def test_run_warns_then_deletes_only_after_notice(connected_db):
    run_async(_add_user("idle-new", 80))
    run_async(_add_user("idle-due", 95, warned_days_ago=15))
    run_async(_add_user("paid", 300, plan="lifetime"))
    run_async(_add_user("payer", 300))
    async def pay():
        async with db.session() as s:
            s.add(PaymentRecord(id=str(uuid.uuid4()), user_id="payer", razorpay_payment_id="pay_1",
                                amount=100, status="captured", plan="monthly",
                                created_at=NOW))
            await s.commit()
    run_async(pay())

    sent = []
    async def fake_send(subject, to, plain, html=None, attachments=None):
        sent.append(to)
        return True

    deleted = []
    async def fake_purge(uid):
        deleted.append(uid)

    # Dry run changes nothing.
    with patch.object(job, "send_email", fake_send):
        run_async(job.run(confirm=False, now=NOW))
    assert sent == [] and deleted == []

    with patch.object(job, "send_email", fake_send), \
         patch("app.users.routes.purge_and_delete_user", fake_purge), \
         patch("app.auth.firebase.init_firebase", lambda: None):
        result = run_async(job.run(confirm=True, now=NOW))
    assert result["warned"] == 1 and deleted == ["idle-due"]

    async def warned():
        async with db.session() as s:
            return (await s.get(UserRecord, "idle-new")).inactivity_warned_at
    assert run_async(warned()) is not None


def test_failed_email_does_not_mark_warned(connected_db):
    run_async(_add_user("idle", 80))

    async def fail_send(*a, **k):
        return False

    with patch.object(job, "send_email", fail_send):
        result = run_async(job.run(confirm=True, now=NOW))
    assert result["warn_failed"] == 1

    async def warned():
        async with db.session() as s:
            return (await s.get(UserRecord, "idle")).inactivity_warned_at
    assert run_async(warned()) is None


# ---- email verification gate ----

@pytest.fixture()
def unverified_client(connected_db):
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        uid="unverified-1", email="someone@example.com", email_verified=False
    )
    c = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
    yield c
    run_async(c.aclose())
    app.dependency_overrides.clear()


def test_unverified_user_can_sync_but_not_use_features(unverified_client):
    r = run_async(unverified_client.post("/api/users/sync", json={"name": "S"}))
    assert r.status_code == 200
    for method, path in [("get", "/api/entries"), ("get", "/api/categories"), ("get", "/api/debts"),
                         ("get", "/api/payments/subscription"), ("put", "/api/users/profile")]:
        kwargs = {"json": {"name": "x"}} if method == "put" else {}
        r = run_async(getattr(unverified_client, method)(path, **kwargs))
        assert r.status_code == 403, path
        assert r.json()["detail"] == "email_not_verified"


def test_unverified_user_can_delete_account(unverified_client):
    run_async(unverified_client.post("/api/users/sync", json={}))
    with patch("app.users.routes.purge_and_delete_user") as purge:
        async def ok(uid):
            return None
        purge.side_effect = ok
        r = run_async(unverified_client.delete("/api/users/me"))
    assert r.status_code == 200


def test_token_provider_decides_verification(monkeypatch):
    async def no_touch(uid):
        return None
    monkeypatch.setattr(fb, "_touch_last_active", no_touch)
    cases = [
        ({"uid": "a", "email_verified": False, "firebase": {"sign_in_provider": "password"}}, False),
        ({"uid": "a", "email_verified": True, "firebase": {"sign_in_provider": "password"}}, True),
        ({"uid": "a", "email_verified": False, "firebase": {"sign_in_provider": "google.com"}}, True),
    ]
    for token, expected in cases:
        monkeypatch.setattr(fb.auth, "verify_id_token", lambda t, _tok=token: _tok)
        user = run_async(fb.get_current_user("Bearer x"))
        assert user.email_verified is expected


def test_last_active_touch_is_throttled(connected_db):
    fb._last_touch.clear()
    old = NOW - timedelta(days=30)
    async def seed():
        async with db.session() as s:
            s.add(UserRecord(firebase_uid="touch-1", email="t@e.com", last_active=old, created_at=old))
            await s.commit()
    async def read():
        async with db.session() as s:
            return (await s.get(UserRecord, "touch-1")).last_active
    run_async(seed())
    run_async(fb._touch_last_active("touch-1"))
    first = run_async(read())
    assert job._utc(first) > old
    # Second call inside the window is a no-op (no extra UPDATE).
    async def set_old():
        async with db.session() as s:
            (await s.get(UserRecord, "touch-1")).last_active = old
            await s.commit()
    run_async(set_old())
    run_async(fb._touch_last_active("touch-1"))
    assert job._utc(run_async(read())) == old
