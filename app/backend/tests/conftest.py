import asyncio
import os
import sys
from datetime import datetime, timezone, timedelta

import httpx
import pytest
from sqlalchemy import delete, event, select

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app.auth.firebase import get_current_user, CurrentUser
from app.core.db import db
from app.core.models import Base, CategoryRecord, UserRecord
from main import app

TEST_UID = "test-user-123"

_LOOP = asyncio.new_event_loop()


def run_async(coro):
    return _LOOP.run_until_complete(coro)


@pytest.fixture(scope="session", autouse=True)
def _session_database():
    async def setup():
        await db.connect("sqlite+aiosqlite:///:memory:")

        # SQLite ignores foreign keys unless asked; Postgres always enforces them.
        # Without this a sign-up that inserted categories before the user row
        # passed here and failed every real registration on Postgres.
        @event.listens_for(db.engine.sync_engine, "connect")
        def _fk_on(dbapi_connection, _record):
            cursor = dbapi_connection.cursor()
            cursor.execute("PRAGMA foreign_keys=ON")
            cursor.close()
        async with db.engine.begin() as connection:
            await connection.run_sync(Base.metadata.create_all)

    run_async(setup())
    yield
    run_async(db.close())
    _LOOP.close()


@pytest.fixture()
def connected_db():
    yield db


@pytest.fixture(autouse=True)
def clear_test_database(_session_database):
    async def clear():
        async with db.session() as session:
            for table in reversed(Base.metadata.sorted_tables):
                await session.execute(delete(table))
            await session.commit()

    run_async(clear())
    yield
    run_async(clear())


async def _seed_premium_user(uid=TEST_UID):
    now = datetime.now(timezone.utc)
    async with db.session() as session:
        existing = await session.get(UserRecord, uid)
        if existing:
            await session.delete(existing)
            await session.flush()
        session.add(
            UserRecord(
                firebase_uid=uid,
                email="test@example.com",
                plan="trial",
                subscription_status="trial",
                trial_start=now,
                trial_end=now + timedelta(days=60),
            )
        )
        await session.commit()


async def _cleanup_user(uid=TEST_UID):
    async with db.session() as session:
        categories = (
            await session.scalars(
                select(CategoryRecord).where(CategoryRecord.user_id == uid)
            )
        ).all()
        for category in categories:
            await session.delete(category)
        user = await session.get(UserRecord, uid)
        if user:
            await session.delete(user)
        await session.commit()


@pytest.fixture()
def client(connected_db):
    app.dependency_overrides[get_current_user] = lambda: CurrentUser(
        uid=TEST_UID, email="test@example.com"
    )
    run_async(_seed_premium_user(TEST_UID))
    c = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
    yield c
    run_async(c.aclose())
    run_async(_cleanup_user(TEST_UID))
    app.dependency_overrides.clear()


@pytest.fixture()
def unauth_client():
    c = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
    yield c
    run_async(c.aclose())
