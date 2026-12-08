import pytest
from sqlalchemy import func, select

from conftest import run_async
from app.core.db import db
from app.core.models import PromoCodeRecord
from main import _cors_configuration, seed_promo_codes


def test_production_cors_requires_exact_origins():
    with pytest.raises(RuntimeError, match="exact origins"):
        _cors_configuration("*", "production")

    origins, regex = _cors_configuration(
        "https://ledger.example.com/", "production"
    )
    assert origins == ["https://ledger.example.com"]
    assert regex is None


def test_development_cors_keeps_local_fallback():
    origins, regex = _cors_configuration("", "development")
    assert origins == ["*"]
    assert regex is not None


def test_startup_promo_seed_is_idempotent(connected_db):
    async def verify():
        await seed_promo_codes()
        await seed_promo_codes()
        async with db.session() as session:
            count = await session.scalar(
                select(func.count()).select_from(PromoCodeRecord)
            )
            early_access = await session.get(PromoCodeRecord, "EARLYACCESS")
            lifetime = await session.get(PromoCodeRecord, "LIFETIMEFREE")
            assert count == 2
            assert early_access.max_redemptions == 11
            assert early_access.redeemed_count == 0
            assert lifetime.max_redemptions is None

    run_async(verify())
