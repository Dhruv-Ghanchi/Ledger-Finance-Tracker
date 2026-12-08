import asyncio

from sqlalchemy import select

from app.core.db import db
from app.core.models import UserRecord, row_to_dict
from app.subscriptions.checker import user_has_premium_access


async def inspect_database():
    await db.connect()
    try:
        async with db.session() as session:
            users = (await session.scalars(select(UserRecord).limit(10))).all()
            for user in users:
                details = row_to_dict(user)
                print(
                    f"User {details.get('email')}: plan={details.get('plan')} "
                    f"trial_end={details.get('trial_end')} -> "
                    f"access={user_has_premium_access(details)}"
                )
    finally:
        await db.close()


if __name__ == "__main__":
    asyncio.run(inspect_database())
