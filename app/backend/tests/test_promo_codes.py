"""Tests for capacity-limited promo code redemption."""
from datetime import datetime, timezone

from conftest import run_async
from app.core.db import db
from app.core.models import PromoCodeRecord
from app.users.routes import apply_promo_code

TEST_CODE = "TESTCAP3"


async def _seed_promo(code, max_redemptions=None, plan="lifetimefree", days=None):
    async with db.session() as session:
        existing = await session.get(PromoCodeRecord, code)
        if existing:
            await session.delete(existing)
        session.add(
            PromoCodeRecord(
                code=code,
                plan=plan,
                days=days,
                max_redemptions=max_redemptions,
                redeemed_count=0,
            )
        )
        await session.commit()


async def _redeem(user, code, now):
    async with db.session() as session:
        async with session.begin():
            return await apply_promo_code(user, code, now, session)


async def _redemption_count(code):
    async with db.session() as session:
        promo = await session.get(PromoCodeRecord, code)
        return promo.redeemed_count if promo else None


async def _delete_promo(code):
    async with db.session() as session:
        promo = await session.get(PromoCodeRecord, code)
        if promo:
            await session.delete(promo)
            await session.commit()


def test_capacity_limited_promo_stops_exactly_at_cap(connected_db):
    run_async(_seed_promo(TEST_CODE, max_redemptions=3))
    try:
        now = datetime.now(timezone.utc)
        statuses = [
            run_async(_redeem({"promo_used": False}, TEST_CODE, now))[1]
            for _ in range(5)
        ]
        assert statuses == ["applied", "applied", "applied", "exhausted", "exhausted"]
        assert run_async(_redemption_count(TEST_CODE)) == 3
    finally:
        run_async(_delete_promo(TEST_CODE))


def test_already_used_promo_short_circuits(connected_db):
    run_async(_seed_promo(TEST_CODE, max_redemptions=3))
    try:
        update, status = run_async(
            _redeem({"promo_used": True}, TEST_CODE, datetime.now(timezone.utc))
        )
        assert status == "already_used"
        assert update == {}
        assert run_async(_redemption_count(TEST_CODE)) == 0
    finally:
        run_async(_delete_promo(TEST_CODE))


def test_invalid_promo_code(connected_db):
    update, status = run_async(
        _redeem({"promo_used": False}, "NOPE_NOT_REAL_CODE", datetime.now(timezone.utc))
    )
    assert status == "invalid"
    assert update == {}


def test_uncapped_promo_has_no_limit(connected_db):
    code = "UNCAPPEDTEST"
    run_async(_seed_promo(code, plan="monthly", days=30))
    try:
        for _ in range(5):
            _, status = run_async(
                _redeem({"promo_used": False}, code, datetime.now(timezone.utc))
            )
            assert status == "applied"
    finally:
        run_async(_delete_promo(code))
