import asyncio
from datetime import datetime, timezone

from sqlalchemy import update

from app.core.db import db
from app.core.models import UserRecord


async def run():
    """Expire trials that have genuinely passed their trial_end.

    Only users whose trial_end is in the past are moved to the free plan.
    Active trials, paid subscriptions, and lifetime plans are never touched.
    Run manually or on a schedule — it is safe to re-run.
    """
    await db.connect()
    try:
        now = datetime.now(timezone.utc)
        async with db.session() as session:
            result = await session.execute(
                update(UserRecord)
                .where(
                    UserRecord.plan == "trial",
                    UserRecord.trial_end.is_not(None),
                    UserRecord.trial_end < now,
                )
                .values(
                    plan="free",
                    subscription_status="free",
                    subscription_expiry=None,
                    updated_at=now,
                )
            )
            await session.commit()
            expired_count = result.rowcount
        print(f"Expired {expired_count} trial(s) whose trial_end has passed.")
    finally:
        await db.close()


if __name__ == "__main__":
    asyncio.run(run())
