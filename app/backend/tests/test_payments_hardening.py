"""Payment rules: access only after Razorpay confirms, no double billing,
late/stale webhooks can't shorten or cut off paid access."""
import json
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from uuid import uuid4

import pytest
from razorpay.errors import SignatureVerificationError
from starlette.requests import Request

import app.payments.routes as pr
from app.core.db import db
from app.core.models import SubscriptionRecord, UserRecord
from app.subscriptions.checker import user_has_premium_access
from app.core.models import row_to_dict
from conftest import TEST_UID, run_async

NOW = datetime.now(timezone.utc)


def _seed(subs, **user_kw):
    async def go():
        async with db.session() as s:
            existing = await s.get(UserRecord, TEST_UID)
            if existing is None:
                s.add(UserRecord(firebase_uid=TEST_UID, email="test@example.com", **user_kw))
            else:
                for k, v in user_kw.items():
                    setattr(existing, k, v)
            await s.flush()
            for i, (sub_id, status, plan) in enumerate(subs):
                s.add(SubscriptionRecord(
                    id=str(uuid4()), user_id=TEST_UID, razorpay_subscription_id=sub_id,
                    plan=plan, status=status, created_at=NOW - timedelta(days=len(subs) - i),
                ))
            await s.commit()
    run_async(go())


def _user():
    async def go():
        async with db.session() as s:
            return await s.get(UserRecord, TEST_UID)
    return run_async(go())


def _webhook(monkeypatch, event, sub_id, status, start=None, end=None):
    monkeypatch.setattr(pr, "verify_webhook_signature", lambda body, sig: None)
    body = json.dumps({"event": event, "payload": {"subscription": {"entity": {
        "id": sub_id, "status": status,
        "current_start": int(start.timestamp()) if start else None,
        "current_end": int(end.timestamp()) if end else None,
    }}}}).encode()

    async def receive():
        return {"type": "http.request", "body": body, "more_body": False}
    run_async(pr.razorpay_webhook(Request({"type": "http", "method": "POST", "headers": []}, receive), "sig"))


def _aware(dt):
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


class FakeClient:
    def __init__(self, sub_status="active", end=None, bad_signature=False):
        self.created = []
        self.end = end or NOW + timedelta(days=30)
        outer = self

        class Utility:
            def verify_subscription_payment_signature(self, params):
                if bad_signature:
                    raise SignatureVerificationError("bad")

        class Customer:
            def create(self, data):
                return {"id": "cust_1"}

        class Subscription:
            def create(self, data):
                outer.created.append(data)
                return {"id": f"sub_new_{len(outer.created)}", "status": "created"}

            def fetch(self, sub_id):
                return {"id": sub_id, "status": sub_status,
                        "current_start": int(NOW.timestamp()), "current_end": int(outer.end.timestamp())}

        self.utility, self.customer, self.subscription = Utility(), Customer(), Subscription()


@pytest.fixture()
def rzp(monkeypatch):
    monkeypatch.setattr(pr.settings, "RAZORPAY_PLAN_MONTHLY", "plan_m")
    monkeypatch.setattr(pr.settings, "RAZORPAY_PLAN_YEARLY", "plan_y")
    monkeypatch.setattr(pr.settings, "RAZORPAY_KEY_ID", "rzp_live_abc")

    def install(**kw):
        fake = FakeClient(**kw)
        monkeypatch.setattr(pr, "get_rzp_client", lambda: fake)
        return fake
    return install


def test_subscribe_returns_server_key_and_finite_yearly_count(client, rzp):
    fake = rzp()
    r = run_async(client.post("/api/payments/subscribe", json={"plan": "yearly"}))
    assert r.status_code == 200
    assert r.json()["key_id"] == "rzp_live_abc"
    assert fake.created[0]["total_count"] == 10
    assert "start_at" not in fake.created[0]


def test_subscribe_does_not_grant_access(client, rzp):
    rzp()
    _seed([], plan="trial", subscription_status="expired", trial_end=NOW - timedelta(days=1))
    run_async(client.post("/api/payments/subscribe", json={"plan": "monthly"}))
    assert not user_has_premium_access(row_to_dict(_user()))


def test_subscribe_blocked_while_previous_payment_confirms(client, rzp):
    rzp()
    _seed([("sub_old", "authenticated", "monthly")])
    r = run_async(client.post("/api/payments/subscribe", json={"plan": "monthly"}))
    assert r.status_code == 409


def test_resubscribe_in_paid_period_starts_at_period_end(client, rzp):
    fake = rzp()
    end = NOW + timedelta(days=12)
    _seed([("sub_old", "cancelled", "monthly")], plan="monthly", subscription_status="cancelled",
          subscription_expiry=end)
    r = run_async(client.post("/api/payments/subscribe", json={"plan": "monthly"}))
    assert r.status_code == 200
    assert fake.created[0]["start_at"] == int(end.timestamp())


def test_verify_activates_from_razorpay_data_only(client, rzp):
    end = NOW + timedelta(days=30)
    rzp(end=end)
    _seed([("sub_1", "created", "monthly")], plan="trial", subscription_status="expired")
    r = run_async(client.post("/api/payments/verify", json={
        "razorpay_payment_id": "pay_1", "razorpay_subscription_id": "sub_1", "razorpay_signature": "ok"}))
    assert r.status_code == 200 and r.json()["active"] is True
    u = _user()
    assert u.plan == "monthly" and u.subscription_status == "active"
    assert user_has_premium_access(row_to_dict(u))


def test_verify_rejects_bad_signature(client, rzp):
    rzp(bad_signature=True)
    _seed([("sub_1", "created", "monthly")], plan="trial", subscription_status="expired")
    r = run_async(client.post("/api/payments/verify", json={
        "razorpay_payment_id": "pay_1", "razorpay_subscription_id": "sub_1", "razorpay_signature": "forged"}))
    assert r.status_code == 400
    assert _user().subscription_status == "expired"


def test_verify_not_active_yet_grants_nothing(client, rzp):
    rzp(sub_status="authenticated")
    _seed([("sub_1", "created", "monthly")], plan="trial", subscription_status="expired")
    r = run_async(client.post("/api/payments/verify", json={
        "razorpay_payment_id": "pay_1", "razorpay_subscription_id": "sub_1", "razorpay_signature": "ok"}))
    assert r.json()["active"] is False
    assert _user().subscription_status == "expired"


def test_verify_rejects_someone_elses_subscription(client, rzp):
    rzp()
    async def other():
        async with db.session() as s:
            s.add(UserRecord(firebase_uid="other", email="o@e.com"))
            await s.flush()
            s.add(SubscriptionRecord(id=str(uuid4()), user_id="other", razorpay_subscription_id="sub_x",
                                     plan="yearly", status="created"))
            await s.commit()
    run_async(other())
    r = run_async(client.post("/api/payments/verify", json={
        "razorpay_payment_id": "pay_1", "razorpay_subscription_id": "sub_x", "razorpay_signature": "ok"}))
    assert r.status_code == 404


def test_late_webhook_never_shortens_paid_time(monkeypatch, connected_db):
    later = NOW + timedelta(days=60)
    _seed([("sub_1", "active", "monthly")], plan="monthly", subscription_status="active", subscription_expiry=later)
    _webhook(monkeypatch, "subscription.activated", "sub_1", "active", NOW - timedelta(days=30), NOW + timedelta(days=1))
    assert _aware(_user().subscription_expiry) == later.replace(microsecond=0) or \
        _aware(_user().subscription_expiry) == later


def test_cancel_of_old_subscription_does_not_cut_off_new_one(monkeypatch, connected_db):
    end = NOW + timedelta(days=30)
    _seed([("sub_old", "cancelled", "monthly"), ("sub_new", "active", "yearly")],
          plan="yearly", subscription_status="active", subscription_expiry=end)
    _webhook(monkeypatch, "subscription.cancelled", "sub_old", "cancelled", None, NOW - timedelta(days=1))
    u = _user()
    assert u.subscription_status == "active" and u.plan == "yearly"


def test_abandoned_checkout_does_not_hide_cancel_of_paid_subscription(monkeypatch, connected_db):
    end = NOW + timedelta(days=20)
    _seed([("sub_paid", "active", "monthly"), ("sub_abandoned", "created", "yearly")],
          plan="monthly", subscription_status="active", subscription_expiry=end)
    _webhook(monkeypatch, "subscription.cancelled", "sub_paid", "cancelled", None, end)
    u = _user()
    assert u.subscription_status == "cancelled" and user_has_premium_access(row_to_dict(u))


def test_halted_subscription_loses_access(monkeypatch, connected_db):
    _seed([("sub_1", "active", "monthly")], plan="monthly", subscription_status="active",
          subscription_expiry=NOW + timedelta(days=3))
    _webhook(monkeypatch, "subscription.halted", "sub_1", "halted", None, NOW + timedelta(days=3))
    assert not user_has_premium_access(row_to_dict(_user()))
