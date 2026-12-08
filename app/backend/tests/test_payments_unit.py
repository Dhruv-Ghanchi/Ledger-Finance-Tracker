import json
from datetime import datetime, timezone
from types import SimpleNamespace
from uuid import uuid4

import pytest
from fastapi import HTTPException
from starlette.requests import Request
from sqlalchemy import select

import app.payments.routes as payment_routes
from app.core.db import db
from app.core.models import PaymentRecord, SubscriptionRecord, UserRecord
from conftest import run_async


def test_webhook_rejects_missing_payment_configuration(monkeypatch):
    monkeypatch.setattr(payment_routes, "get_rzp_client", lambda: None)

    with pytest.raises(HTTPException) as exc_info:
        payment_routes.verify_webhook_signature(b"{}", "signature")

    assert exc_info.value.status_code == 503


def test_webhook_verifies_exact_raw_body(monkeypatch):
    verified = {}

    class FakeUtility:
        def verify_webhook_signature(self, body, signature, secret):
            verified.update(body=body, signature=signature, secret=secret)

    monkeypatch.setattr(
        payment_routes,
        "get_rzp_client",
        lambda: SimpleNamespace(utility=FakeUtility()),
    )
    monkeypatch.setattr(
        payment_routes.settings, "RAZORPAY_WEBHOOK_SECRET", "test-secret"
    )

    payment_routes.verify_webhook_signature(b'{"event":"test"}', "test-signature")

    assert verified == {
        "body": '{"event":"test"}',
        "signature": "test-signature",
        "secret": "test-secret",
    }


def test_gateway_errors_are_sanitized():
    def fail_with_sensitive_details():
        raise RuntimeError("provider response includes private details")

    with pytest.raises(HTTPException) as exc_info:
        run_async(
            payment_routes._gateway_call(
                "test operation", fail_with_sensitive_details
            )
        )

    assert exc_info.value.status_code == 502
    assert "private details" not in exc_info.value.detail


def test_payment_update_is_idempotent_and_preserves_original_id():
    async def exercise():
        async with db.session() as session:
            session.add(UserRecord(firebase_uid="payment-user", email="p@example.com"))
            await session.commit()

        async with db.session() as session:
            async with session.begin():
                await payment_routes.record_payment(session, {
                    "id": "local-payment-id",
                    "user_id": "payment-user",
                    "razorpay_payment_id": "pay-provider-id",
                    "amount": 500,
                    "status": "captured",
                })
        async with db.session() as session:
            async with session.begin():
                await payment_routes.record_payment(session, {
                    "id": "new-local-payment-id",
                    "user_id": "payment-user",
                    "razorpay_payment_id": "pay-provider-id",
                    "amount": 500,
                    "status": "failed",
                })
            payment = await session.scalar(
                select(PaymentRecord).where(
                    PaymentRecord.razorpay_payment_id == "pay-provider-id"
                )
            )
            assert payment.id == "local-payment-id"
            assert payment.status == "failed"
    run_async(exercise())


def test_authenticated_subscription_does_not_activate_paid_entitlement(monkeypatch):
    async def seed():
        async with db.session() as session:
            session.add(UserRecord(firebase_uid="user-1", email="user@example.com", plan="trial"))
            await session.flush()  # parent row first: subscriptions.user_id is a foreign key
            session.add_all([
                SubscriptionRecord(
                    id=str(uuid4()), user_id="user-1", razorpay_subscription_id="sub-1",
                    plan="monthly", status="created",
                ),
            ])
            await session.commit()
    run_async(seed())
    monkeypatch.setattr(payment_routes, "verify_webhook_signature", lambda body, sig: None)
    body = json.dumps({
        "event": "subscription.authenticated",
        "payload": {
            "subscription": {
                "entity": {
                    "id": "sub-1",
                    "status": "authenticated",
                    "current_start": None,
                    "current_end": None,
                }
            }
        },
    }).encode()

    async def receive():
        return {"type": "http.request", "body": body, "more_body": False}

    request = Request({"type": "http", "method": "POST", "headers": []}, receive)
    run_async(payment_routes.razorpay_webhook(request, "test-signature"))

    async def verify():
        async with db.session() as session:
            user = await session.get(UserRecord, "user-1")
            subscription = await session.scalar(
                select(SubscriptionRecord).where(
                    SubscriptionRecord.razorpay_subscription_id == "sub-1"
                )
            )
            assert user.plan == "trial"
            assert subscription.status == "authenticated"
    run_async(verify())


def test_active_subscription_with_period_end_activates_paid_entitlement(monkeypatch):
    async def seed():
        async with db.session() as session:
            session.add(UserRecord(firebase_uid="user-1", email="user@example.com", plan="trial"))
            await session.flush()  # parent row first: subscriptions.user_id is a foreign key
            session.add_all([
                SubscriptionRecord(
                    id=str(uuid4()), user_id="user-1", razorpay_subscription_id="sub-1",
                    plan="yearly", status="created",
                ),
            ])
            await session.commit()
    run_async(seed())
    expiry_timestamp = int(datetime.now(timezone.utc).timestamp()) + 3600
    monkeypatch.setattr(payment_routes, "verify_webhook_signature", lambda body, sig: None)
    body = json.dumps({
        "event": "subscription.activated",
        "payload": {
            "subscription": {
                "entity": {
                    "id": "sub-1",
                    "status": "active",
                    "current_start": expiry_timestamp - 3600,
                    "current_end": expiry_timestamp,
                }
            }
        },
    }).encode()

    async def receive():
        return {"type": "http.request", "body": body, "more_body": False}

    request = Request({"type": "http", "method": "POST", "headers": []}, receive)
    run_async(payment_routes.razorpay_webhook(request, "test-signature"))

    async def verify():
        async with db.session() as session:
            user = await session.get(UserRecord, "user-1")
            assert user.plan == "yearly"
            assert user.subscription_status == "active"
            assert user.subscription_expiry.replace(tzinfo=timezone.utc) == datetime.fromtimestamp(
                expiry_timestamp, tz=timezone.utc
            )
    run_async(verify())
