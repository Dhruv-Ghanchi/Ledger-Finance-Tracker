from datetime import date
from decimal import Decimal

import pytest
from bson import ObjectId
from sqlalchemy import select

from conftest import run_async
from app.core.db import db
from app.core.models import EntryRecord, UserRecord
from scripts.atlas_to_postgres import (
    ImportValidationError,
    _new_report,
    _import_source,
    _source_preflight,
    map_document,
)


def test_entry_mapping_preserves_source_id_and_unknown_fields():
    source_id = ObjectId("656565656565656565656565")
    report = _new_report()

    entry = map_document(
        "entries",
        {
            "_id": source_id,
            "id": "entry-1",
            "user_id": "firebase-user",
            "date": "2025-03-04",
            "amount": 12.34,
            "type": "expense",
            "scope": "personal",
            "category": "Food",
            "note": "Lunch",
            "legacy_flag": True,
        },
        report,
    )

    assert entry.id == "entry-1"
    assert entry.entry_date == date(2025, 3, 4)
    assert entry.amount == Decimal("12.34")
    assert entry.extra_data == {
        "legacy_flag": True,
        "_atlas_source_id": {"$oid": str(source_id)},
    }


def test_rupee_precision_anomaly_is_reported_for_explicit_approval():
    report = _new_report()

    entry = map_document(
        "entries",
        {
            "id": "entry-2",
            "user_id": "firebase-user",
            "date": "2025-03-04",
            "amount": "1.235",
            "type": "expense",
            "scope": "personal",
            "category": "Food",
        },
        report,
    )

    assert entry.amount == Decimal("1.24")
    assert report["rounding_count"] == 1
    assert report["rounding_samples"] == ["entries.entry-2.amount"]


def test_invalid_dates_and_non_finite_money_are_rejected():
    report = _new_report()
    document = {
        "id": "entry-3",
        "user_id": "firebase-user",
        "date": "2025-02-30",
        "amount": "NaN",
        "type": "expense",
        "scope": "personal",
        "category": "Food",
    }

    with pytest.raises(ImportValidationError, match="valid YYYY-MM-DD date"):
        map_document("entries", document, report)

    document["date"] = "2025-02-28"
    with pytest.raises(ImportValidationError, match="finite, non-negative"):
        document["amount"] = "NaN"
        map_document("entries", document, report)


class FakeCursor:
    def __init__(self, documents):
        self.documents = documents

    def sort(self, *_args):
        return self

    def __aiter__(self):
        async def iterate():
            for document in self.documents:
                yield document
        return iterate()


class FakeCollection:
    def __init__(self, documents):
        self.documents = documents

    def find(self, *_args):
        return FakeCursor(self.documents)


class FakeAtlas:
    def __init__(self, collections):
        self.collections = {
            name: FakeCollection(documents)
            for name, documents in collections.items()
        }

    async def list_collection_names(self):
        return list(self.collections)

    def __getitem__(self, name):
        return self.collections[name]


def test_source_import_is_atomic_and_reconciles_count_and_totals(connected_db):
    source = FakeAtlas({
        "users": [{
            "firebase_uid": "atlas-user",
            "email": "atlas@example.com",
            "plan": "trial",
        }],
        "entries": [{
            "_id": ObjectId("656565656565656565656566"),
            "id": "atlas-entry",
            "user_id": "atlas-user",
            "date": "2025-03-04",
            "amount": "18.25",
            "type": "expense",
            "scope": "personal",
            "category": "Food",
        }],
    })

    async def import_and_verify():
        report = await _source_preflight(source)
        assert report["error_count"] == 0
        await _import_source(source, report, allow_rounding=False)
        async with db.session() as session:
            user = await session.get(UserRecord, "atlas-user")
            entry = await session.get(EntryRecord, "atlas-entry")
            assert user.email == "atlas@example.com"
            assert entry.amount == Decimal("18.25")
            assert entry.extra_data["_atlas_source_id"] == {
                "$oid": "656565656565656565656566"
            }

    run_async(import_and_verify())


def test_default_owner_requires_explicit_existing_uid(connected_db):
    source = FakeAtlas({
        "users": [{"firebase_uid": "atlas-user", "email": "atlas@example.com"}],
        "entries": [{
            "id": "ownerless-entry",
            "date": "2025-03-04",
            "amount": "18.25",
            "type": "expense",
            "scope": "personal",
            "category": "Food",
        }],
    })

    async def verify():
        without_override = await _source_preflight(source)
        assert without_override["error_count"] > 0

        with_override = await _source_preflight(source, default_user_id="atlas-user")
        assert with_override["error_count"] == 0
        await _import_source(
            source,
            with_override,
            allow_rounding=False,
            default_user_id="atlas-user",
        )
        async with db.session() as session:
            entry = await session.get(EntryRecord, "ownerless-entry")
            assert entry.user_id == "atlas-user"

    run_async(verify())
