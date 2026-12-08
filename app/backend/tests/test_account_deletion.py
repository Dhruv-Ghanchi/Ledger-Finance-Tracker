"""Tests for DELETE /api/users/me — full account + data purge."""
import pytest
from datetime import date, datetime, timezone
from decimal import Decimal
from sqlalchemy import delete, func, select

from app.core.db import db
from app.core.models import (
    CategoryRecord,
    DebtRecord,
    EntryRecord,
    PaymentRecord,
    SubscriptionRecord,
    UserRecord,
)
import app.users.routes as users_routes
from conftest import TEST_UID, run_async


@pytest.fixture(autouse=True)
def _no_real_firebase_delete(monkeypatch):
    """delete_account calls firebase_admin's delete_user; TEST_UID isn't a real
    Firebase user, so stub it out rather than hitting the live Firebase API."""
    calls = []
    monkeypatch.setattr(users_routes.firebase_auth, "delete_user", lambda uid: calls.append(uid))
    return calls


async def _seed_all_collections(uid=TEST_UID):
    async with db.session() as session:
        session.add_all([
            EntryRecord(
                id="e1", user_id=uid, entry_date=date.today(), amount=Decimal("100"),
                entry_type="expense", scope="personal", category="Test",
            ),
            CategoryRecord(
                id="c1", user_id=uid, name="Test", category_type="expense",
            ),
            DebtRecord(
                id="d1", user_id=uid, person_name="Test", amount=Decimal("50"),
                debt_type="to_pay", expected_date=date.today(), status="pending",
            ),
            SubscriptionRecord(
                id="s1", user_id=uid, plan="monthly", status="active",
            ),
            PaymentRecord(
                id="p1", user_id=uid, razorpay_payment_id="pay-p1", amount=999,
                status="captured",
            ),
        ])
        await session.commit()


async def _cleanup_all(uid=TEST_UID):
    async with db.session() as session:
        for model in (
            EntryRecord,
            CategoryRecord,
            DebtRecord,
            SubscriptionRecord,
            PaymentRecord,
        ):
            await session.execute(delete(model).where(model.user_id == uid))
        await session.execute(delete(UserRecord).where(UserRecord.firebase_uid == uid))
        await session.commit()


async def _count_all(uid=TEST_UID):
    async with db.session() as session:
        counts = {}
        for name, model in (
            ("entries", EntryRecord),
            ("categories", CategoryRecord),
            ("debts", DebtRecord),
            ("subscriptions", SubscriptionRecord),
            ("payments", PaymentRecord),
        ):
            counts[name] = await session.scalar(
                select(func.count()).select_from(model).where(model.user_id == uid)
            )
        counts["users"] = await session.scalar(
            select(func.count())
            .select_from(UserRecord)
            .where(UserRecord.firebase_uid == uid)
        )
    return counts


def test_delete_account_purges_every_collection(client, _no_real_firebase_delete):
    run_async(_seed_all_collections())
    try:
        counts_before = run_async(_count_all())
        assert all(v > 0 for v in counts_before.values()), f"seed didn't land: {counts_before}"

        resp = run_async(client.delete("/api/users/me"))
        assert resp.status_code == 200
        assert resp.json() == {"ok": True}

        counts_after = run_async(_count_all())
        assert all(v == 0 for v in counts_after.values()), f"leftover data: {counts_after}"
        assert _no_real_firebase_delete == [TEST_UID]
    finally:
        run_async(_cleanup_all())


def test_delete_account_requires_auth(unauth_client):
    resp = run_async(unauth_client.delete("/api/users/me"))
    assert resp.status_code == 401
