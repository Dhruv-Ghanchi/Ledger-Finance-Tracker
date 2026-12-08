"""Dry-run-first importer for migrating Ledger collections from MongoDB Atlas."""

import argparse
import asyncio
import base64
import hashlib
import json
import math
import sys
import uuid
from datetime import date, datetime, timezone
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from pathlib import Path
from typing import Any

from bson import Binary, Decimal128, ObjectId
from motor.motor_asyncio import AsyncIOMotorClient
from sqlalchemy import func, select

BACKEND_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BACKEND_DIR))

from app.core.config import settings  # noqa: E402
from app.core.db import db  # noqa: E402
from app.core.models import (  # noqa: E402
    Base,
    CategoryRecord,
    ContactRecord,
    DebtRecord,
    EntryRecord,
    PaymentRecord,
    PromoCodeRecord,
    SubscriptionRecord,
    UserRecord,
)

COLLECTION_MODELS = {
    "users": UserRecord,
    "categories": CategoryRecord,
    "entries": EntryRecord,
    "debts": DebtRecord,
    "subscriptions": SubscriptionRecord,
    "payments": PaymentRecord,
    "promo_codes": PromoCodeRecord,
    "contacts": ContactRecord,
}
IMPORT_ORDER = tuple(COLLECTION_MODELS)
ID_NAMESPACE = uuid.UUID("0db66a7e-9af7-4ee7-81dd-058a65fe6f3a")
MONEY_QUANTUM = Decimal("0.01")
MAX_MONEY = Decimal("9999999999999999.99")


class ImportValidationError(ValueError):
    pass


def _json_safe(value: Any) -> Any:
    if isinstance(value, ObjectId):
        return {"$oid": str(value)}
    if isinstance(value, Decimal128):
        return {"$numberDecimal": str(value)}
    if isinstance(value, Binary):
        return {"$binary": base64.b64encode(bytes(value)).decode("ascii")}
    if isinstance(value, datetime):
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc).isoformat()
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, dict):
        return {str(key): _json_safe(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_json_safe(item) for item in value]
    if isinstance(value, float) and not math.isfinite(value):
        raise ImportValidationError("non-finite float cannot be preserved in JSON")
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    raise ImportValidationError(f"unsupported BSON value type: {type(value).__name__}")


def _extra_data(document: dict[str, Any], known_fields: set[str]) -> dict[str, Any]:
    extras = dict(document.get("extra_data") or {})
    extras.update(
        {
            key: value
            for key, value in document.items()
            if key not in known_fields and key not in ("_id", "extra_data")
        }
    )
    extras = {key: value for key, value in extras.items() if key not in known_fields}
    if "_id" in document:
        extras["_atlas_source_id"] = _json_safe(document["_id"])
    return _json_safe(extras)


def _stable_id(collection: str, document: dict[str, Any]) -> str:
    original = document.get("id")
    if original:
        identifier = str(original)
        if len(identifier) <= 36:
            return identifier
    source_id = document.get("_id")
    if source_id is None:
        source_id = json.dumps(_json_safe(document), sort_keys=True, default=str)
    return str(uuid.uuid5(ID_NAMESPACE, f"{collection}:{source_id}"))


def _datetime(value: Any, field: str, default: datetime | None = None) -> datetime | None:
    if value is None or value == "":
        return default
    if isinstance(value, datetime):
        result = value
    elif isinstance(value, (int, float)):
        result = datetime.fromtimestamp(value, tz=timezone.utc)
    elif isinstance(value, str):
        try:
            result = datetime.fromisoformat(value.replace("Z", "+00:00"))
        except ValueError as exc:
            raise ImportValidationError(f"{field} is not a valid ISO timestamp") from exc
    else:
        raise ImportValidationError(f"{field} has an unsupported timestamp type")
    if result.tzinfo is None:
        result = result.replace(tzinfo=timezone.utc)
    return result.astimezone(timezone.utc)


def _date(value: Any, field: str) -> date:
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    if isinstance(value, str):
        try:
            return date.fromisoformat(value[:10])
        except ValueError as exc:
            raise ImportValidationError(f"{field} is not a valid YYYY-MM-DD date") from exc
    raise ImportValidationError(f"{field} is missing or has an unsupported date type")


def _money(value: Any, field: str, report: dict[str, Any]) -> Decimal:
    try:
        amount = Decimal(str(value))
    except (InvalidOperation, ValueError) as exc:
        raise ImportValidationError(f"{field} is not a valid amount") from exc
    if not amount.is_finite() or amount < 0:
        raise ImportValidationError(f"{field} must be a finite, non-negative amount")
    if amount > MAX_MONEY + MONEY_QUANTUM:
        raise ImportValidationError(f"{field} exceeds Numeric(18, 2) capacity")
    try:
        normalized = amount.quantize(MONEY_QUANTUM, rounding=ROUND_HALF_UP)
    except InvalidOperation as exc:
        raise ImportValidationError(f"{field} exceeds Numeric(18, 2) capacity") from exc
    if normalized != amount:
        report["rounding_count"] += 1
        if len(report["rounding_samples"]) < 10:
            report["rounding_samples"].append(field)
    if normalized > MAX_MONEY:
        raise ImportValidationError(f"{field} exceeds Numeric(18, 2) capacity")
    return normalized


def _bounded_string(value: Any, field: str, max_length: int, *, required: bool = False) -> str:
    if value is None:
        value = ""
    result = str(value)
    if required and not result:
        raise ImportValidationError(f"{field} is required")
    if len(result) > max_length:
        raise ImportValidationError(f"{field} exceeds its {max_length}-character limit")
    return result


def _integer(value: Any, field: str, *, minimum: int = 0, maximum: int | None = None) -> int:
    try:
        numeric = Decimal(str(value))
    except (InvalidOperation, ValueError) as exc:
        raise ImportValidationError(f"{field} must be an integer") from exc
    if not numeric.is_finite() or numeric != numeric.to_integral_value():
        raise ImportValidationError(f"{field} must be an integer")
    result = int(numeric)
    if result < minimum or (maximum is not None and result > maximum):
        raise ImportValidationError(f"{field} is outside the supported range")
    return result


def _boolean(value: Any, field: str) -> bool:
    if isinstance(value, bool):
        return value
    if value in (0, 1):
        return bool(value)
    if isinstance(value, str):
        normalized = value.strip().lower()
        if normalized in ("true", "1", "yes"):
            return True
        if normalized in ("false", "0", "no", ""):
            return False
    raise ImportValidationError(f"{field} must be a boolean")


def _choice(value: Any, field: str, allowed: set[str]) -> str:
    result = str(value or "")
    if result not in allowed:
        raise ImportValidationError(f"{field} must be one of {', '.join(sorted(allowed))}")
    return result


def map_document(collection: str, document: dict[str, Any], report: dict[str, Any]):
    known_fields = set()
    source_id = _stable_id(collection, document)

    if collection == "users":
        uid = document.get("firebase_uid")
        if not uid:
            raise ImportValidationError("firebase_uid is required")
        known_fields = {
            "firebase_uid", "email", "name", "profile_picture", "phone", "provider",
            "created_at", "updated_at", "last_active", "plan", "subscription_status",
            "trial_start", "trial_end", "subscription_expiry", "promo_used", "promo_code",
            "promo_expiry", "razorpay_customer_id",
        }
        return UserRecord(
            firebase_uid=_bounded_string(uid, "firebase_uid", 128, required=True),
            email=_bounded_string(document.get("email"), "email", 320),
            name=_bounded_string(document.get("name"), "name", 200),
            profile_picture=str(document.get("profile_picture") or ""),
            phone=_bounded_string(document.get("phone"), "phone", 40),
            provider=_bounded_string(document.get("provider"), "provider", 40),
            created_at=_datetime(document.get("created_at"), "created_at", datetime.now(timezone.utc)),
            updated_at=_datetime(document.get("updated_at"), "updated_at", datetime.now(timezone.utc)),
            last_active=_datetime(document.get("last_active"), "last_active", datetime.now(timezone.utc)),
            plan=str(document.get("plan") or "trial"),
            subscription_status=str(document.get("subscription_status") or "trial"),
            trial_start=_datetime(document.get("trial_start"), "trial_start"),
            trial_end=_datetime(document.get("trial_end"), "trial_end"),
            subscription_expiry=_datetime(document.get("subscription_expiry"), "subscription_expiry"),
            promo_used=_boolean(document.get("promo_used", False), "promo_used"),
            promo_code=document.get("promo_code"),
            promo_expiry=_datetime(document.get("promo_expiry"), "promo_expiry"),
            razorpay_customer_id=(
                _bounded_string(document["razorpay_customer_id"], "razorpay_customer_id", 80)
                if document.get("razorpay_customer_id") is not None
                else None
            ),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "entries":
        known_fields = {"id", "user_id", "date", "amount", "type", "scope", "category", "note"}
        return EntryRecord(
            id=source_id,
            user_id=_bounded_string(document.get("user_id"), "user_id", 128, required=True),
            entry_date=_date(document.get("date"), "date"),
            amount=_money(document.get("amount"), f"{collection}.{source_id}.amount", report),
            entry_type=_choice(document.get("type"), "type", {"income", "expense"}),
            scope=_choice(document.get("scope"), "scope", {"personal", "business"}),
            category=_bounded_string(document.get("category"), "category", 120, required=True),
            note=str(document.get("note") or ""),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "categories":
        known_fields = {"id", "user_id", "name", "type", "category_type", "is_preset", "created_at"}
        return CategoryRecord(
            id=source_id,
            user_id=_bounded_string(document.get("user_id"), "user_id", 128, required=True),
            name=_bounded_string(document.get("name"), "name", 120, required=True),
            category_type=_bounded_string(
                document.get("type") or document.get("category_type"),
                "type",
                20,
                required=True,
            ),
            is_preset=_boolean(document.get("is_preset", False), "is_preset"),
            created_at=_datetime(document.get("created_at"), "created_at"),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "debts":
        known_fields = {
            "id", "user_id", "person_name", "amount", "type", "debt_type",
            "expected_date", "note", "status", "settled_at", "created_at",
        }
        return DebtRecord(
            id=source_id,
            user_id=_bounded_string(document.get("user_id"), "user_id", 128, required=True),
            person_name=_bounded_string(document.get("person_name"), "person_name", 200, required=True),
            amount=_money(document.get("amount"), f"{collection}.{source_id}.amount", report),
            debt_type=_choice(
                document.get("type") or document.get("debt_type"),
                "type",
                {"to_pay", "to_collect"},
            ),
            expected_date=_date(document.get("expected_date"), "expected_date"),
            note=str(document.get("note") or ""),
            status=_choice(document.get("status") or "pending", "status", {"pending", "settled"}),
            settled_at=_datetime(document.get("settled_at"), "settled_at"),
            created_at=_datetime(document.get("created_at"), "created_at", datetime.now(timezone.utc)),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "subscriptions":
        known_fields = {
            "id", "user_id", "razorpay_customer_id", "razorpay_subscription_id",
            "plan", "status", "start_date", "expiry_date", "cancel_at_period_end", "created_at",
        }
        return SubscriptionRecord(
            id=source_id,
            user_id=_bounded_string(document.get("user_id"), "user_id", 128, required=True),
            razorpay_customer_id=(
                _bounded_string(document["razorpay_customer_id"], "razorpay_customer_id", 80)
                if document.get("razorpay_customer_id") is not None
                else None
            ),
            razorpay_subscription_id=(
                _bounded_string(document["razorpay_subscription_id"], "razorpay_subscription_id", 80)
                if document.get("razorpay_subscription_id") is not None
                else None
            ),
            plan=_bounded_string(document.get("plan"), "plan", 40, required=True),
            status=_bounded_string(document.get("status"), "status", 40, required=True),
            start_date=_datetime(document.get("start_date"), "start_date"),
            expiry_date=_datetime(document.get("expiry_date"), "expiry_date"),
            cancel_at_period_end=_boolean(
                document.get("cancel_at_period_end", False),
                "cancel_at_period_end",
            ),
            created_at=_datetime(document.get("created_at"), "created_at", datetime.now(timezone.utc)),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "payments":
        known_fields = {
            "id", "user_id", "razorpay_payment_id", "razorpay_subscription_id",
            "plan", "amount", "status", "created_at",
        }
        amount = _integer(
            document.get("amount"),
            "payment amount in paise",
            maximum=9_223_372_036_854_775_807,
        )
        return PaymentRecord(
            id=source_id,
            user_id=_bounded_string(document.get("user_id"), "user_id", 128, required=True),
            razorpay_payment_id=_bounded_string(
                document.get("razorpay_payment_id"),
                "razorpay_payment_id",
                80,
                required=True,
            ),
            razorpay_subscription_id=document.get("razorpay_subscription_id"),
            plan=document.get("plan"),
            amount=amount,
            status=_bounded_string(document.get("status"), "status", 40, required=True),
            created_at=_datetime(document.get("created_at"), "created_at", datetime.now(timezone.utc)),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "promo_codes":
        known_fields = {
            "code", "plan", "days", "active", "max_redemptions", "redeemed_count", "created_at",
        }
        return PromoCodeRecord(
            code=_bounded_string(document.get("code"), "code", 80, required=True),
            plan=_bounded_string(document.get("plan") or "monthly", "plan", 40),
            days=(
                _integer(document["days"], "days", maximum=2_147_483_647)
                if document.get("days") is not None
                else None
            ),
            active=_boolean(document.get("active", True), "active"),
            max_redemptions=(
                _integer(
                    document["max_redemptions"],
                    "max_redemptions",
                    maximum=2_147_483_647,
                )
                if document.get("max_redemptions") is not None
                else None
            ),
            redeemed_count=_integer(
                document.get("redeemed_count") or 0,
                "redeemed_count",
                maximum=2_147_483_647,
            ),
            created_at=_datetime(document.get("created_at"), "created_at"),
            extra_data=_extra_data(document, known_fields),
        )

    if collection == "contacts":
        known_fields = {"id", "name", "email", "message", "ip", "created_at", "status"}
        return ContactRecord(
            id=source_id,
            name=str(document.get("name") or ""),
            email=str(document.get("email") or ""),
            message=str(document.get("message") or ""),
            ip=str(document.get("ip") or ""),
            created_at=_datetime(document.get("created_at"), "created_at", datetime.now(timezone.utc)),
            status=str(document.get("status") or "new"),
            extra_data=_extra_data(document, known_fields),
        )

    raise ImportValidationError(f"unsupported collection: {collection}")


def _new_report() -> dict[str, Any]:
    return {
        "counts": {name: 0 for name in IMPORT_ORDER},
        "entries_amount_rupees": Decimal("0.00"),
        "debts_amount_rupees": Decimal("0.00"),
        "payments_amount_paise": 0,
        "rounding_count": 0,
        "rounding_samples": [],
        "errors": [],
        "error_count": 0,
        "uids": set(),
        "ids": {name: set() for name in IMPORT_ORDER},
        "category_keys": set(),
        "payment_keys": set(),
        "subscription_keys": set(),
        "source_fingerprints": {},
        "unexpected_collections": [],
    }


def _add_error(report: dict[str, Any], collection: str, identifier: Any, message: str):
    report["error_count"] += 1
    if len(report["errors"]) < 20:
        report["errors"].append(
            {"collection": collection, "document_id": str(identifier), "error": message}
        )


def _with_default_owner(collection_name: str, document: dict[str, Any], default_user_id: str | None):
    owner_scoped = {
        "categories",
        "entries",
        "debts",
        "subscriptions",
        "payments",
    }
    if (
        collection_name in owner_scoped
        and not document.get("user_id")
        and default_user_id
    ):
        return {**document, "user_id": default_user_id}
    return document


async def _scan_source(
    database,
    report: dict[str, Any],
    *,
    default_user_id: str | None = None,
):
    collection_names = set(await database.list_collection_names())
    report["unexpected_collections"] = sorted(collection_names - set(IMPORT_ORDER))

    for collection_name in IMPORT_ORDER:
        if collection_name not in collection_names:
            continue
        collection = database[collection_name]
        fingerprint = hashlib.sha256()
        async for document in collection.find({}).sort("_id", 1):
            encoded = json.dumps(
                _json_safe(document), sort_keys=True, separators=(",", ":"), ensure_ascii=False
            ).encode("utf-8")
            fingerprint.update(hashlib.sha256(encoded).digest())
            report["counts"][collection_name] += 1
            identifier = document.get("id", document.get("_id", "<missing>"))
            try:
                normalized_document = _with_default_owner(
                    collection_name, document, default_user_id
                )
                record = map_document(collection_name, normalized_document, report)
                if collection_name == "users":
                    uid = record.firebase_uid
                    if uid in report["uids"]:
                        raise ImportValidationError("duplicate firebase_uid")
                    report["uids"].add(uid)
                else:
                    record_id = record.code if collection_name == "promo_codes" else record.id
                    if not record_id:
                        raise ImportValidationError("required record id is missing")
                    if record_id in report["ids"][collection_name]:
                        raise ImportValidationError("duplicate record id")
                    report["ids"][collection_name].add(record_id)
                    if collection_name in ("entries", "categories", "debts", "subscriptions", "payments"):
                        if not record.user_id:
                            raise ImportValidationError("user_id is required")
                    if collection_name == "categories":
                        key = (record.user_id, record.name, record.category_type)
                        if key in report["category_keys"]:
                            raise ImportValidationError("duplicate user/category/type")
                        report["category_keys"].add(key)
                    if collection_name == "payments":
                        if not record.razorpay_payment_id:
                            raise ImportValidationError("razorpay_payment_id is required")
                        if record.razorpay_payment_id in report["payment_keys"]:
                            raise ImportValidationError("duplicate razorpay_payment_id")
                        report["payment_keys"].add(record.razorpay_payment_id)
                    if collection_name == "subscriptions" and record.razorpay_subscription_id:
                        if record.razorpay_subscription_id in report["subscription_keys"]:
                            raise ImportValidationError("duplicate razorpay_subscription_id")
                        report["subscription_keys"].add(record.razorpay_subscription_id)
                    if collection_name == "entries":
                        report["entries_amount_rupees"] += record.amount
                    elif collection_name == "debts":
                        report["debts_amount_rupees"] += record.amount
                    elif collection_name == "payments":
                        report["payments_amount_paise"] += record.amount
            except (ImportValidationError, TypeError, ValueError) as exc:
                _add_error(report, collection_name, identifier, str(exc))
        report["source_fingerprints"][collection_name] = fingerprint.hexdigest()


async def _assert_users_exist(
    database,
    report: dict[str, Any],
    default_user_id: str | None = None,
):
    for collection_name in ("categories", "entries", "debts", "subscriptions", "payments"):
        if collection_name not in set(await database.list_collection_names()):
            continue
        async for document in database[collection_name].find({}, {"user_id": 1, "_id": 1}):
            uid = document.get("user_id") or default_user_id
            if uid and str(uid) not in report["uids"]:
                _add_error(
                    report,
                    collection_name,
                    document.get("id", document.get("_id", "<missing>")),
                    "user_id does not match an imported user",
                )
            elif not uid:
                _add_error(
                    report,
                    collection_name,
                    document.get("id", document.get("_id", "<missing>")),
                    "user_id is required",
                )


async def _source_preflight(
    database,
    default_user_id: str | None = None,
) -> dict[str, Any]:
    report = _new_report()
    await _scan_source(database, report, default_user_id=default_user_id)
    await _assert_users_exist(database, report, default_user_id)
    return report


async def _target_counts(session) -> dict[str, int]:
    counts = {}
    for collection_name, model in COLLECTION_MODELS.items():
        counts[collection_name] = await session.scalar(
            select(func.count()).select_from(model)
        )
    return counts


async def _import_source(
    database,
    expected_report: dict[str, Any],
    allow_rounding: bool,
    default_user_id: str | None = None,
):
    seen = _new_report()
    async with db.session() as session:
        async with session.begin():
            target_counts = await _target_counts(session)
            if any(target_counts.values()):
                raise ImportValidationError(
                    "PostgreSQL target must be empty before importing; found existing rows"
                )

            for collection_name in IMPORT_ORDER:
                if collection_name not in set(await database.list_collection_names()):
                    continue
                batch = []
                fingerprint = hashlib.sha256()
                async for document in database[collection_name].find({}).sort("_id", 1):
                    encoded = json.dumps(
                        _json_safe(document), sort_keys=True, separators=(",", ":"), ensure_ascii=False
                    ).encode("utf-8")
                    fingerprint.update(hashlib.sha256(encoded).digest())
                    normalized_document = _with_default_owner(
                        collection_name, document, default_user_id
                    )
                    record = map_document(collection_name, normalized_document, seen)
                    batch.append(record)
                    seen["counts"][collection_name] += 1
                    if collection_name == "users":
                        seen["uids"].add(record.firebase_uid)
                    else:
                        record_id = record.code if collection_name == "promo_codes" else record.id
                        seen["ids"][collection_name].add(record_id)
                    if collection_name == "entries":
                        seen["entries_amount_rupees"] += record.amount
                    elif collection_name == "debts":
                        seen["debts_amount_rupees"] += record.amount
                    elif collection_name == "payments":
                        seen["payments_amount_paise"] += record.amount
                    if len(batch) >= 500:
                        session.add_all(batch)
                        await session.flush()
                        batch.clear()
                if batch:
                    session.add_all(batch)
                    await session.flush()
                seen["source_fingerprints"][collection_name] = fingerprint.hexdigest()

            if seen["counts"] != expected_report["counts"]:
                raise ImportValidationError(
                    "Atlas row counts changed after preflight; transaction rolled back"
                )
            if seen["source_fingerprints"] != expected_report["source_fingerprints"]:
                raise ImportValidationError(
                    "Atlas documents changed after preflight; transaction rolled back"
                )
            if (
                seen["entries_amount_rupees"] != expected_report["entries_amount_rupees"]
                or seen["debts_amount_rupees"] != expected_report["debts_amount_rupees"]
                or seen["payments_amount_paise"] != expected_report["payments_amount_paise"]
            ):
                raise ImportValidationError(
                    "Atlas monetary totals changed after preflight; transaction rolled back"
                )
            if seen["rounding_count"] != expected_report["rounding_count"]:
                raise ImportValidationError(
                    "Atlas precision anomalies changed after preflight; transaction rolled back"
                )
            if seen["rounding_count"] and not allow_rounding:
                raise ImportValidationError("rounding requires --allow-rounding")

            inserted_counts = await _target_counts(session)
            if inserted_counts != expected_report["counts"]:
                raise ImportValidationError(
                    "PostgreSQL row counts do not match Atlas; transaction rolled back"
                )

            entries_total = await session.scalar(select(func.sum(EntryRecord.amount)))
            debts_total = await session.scalar(select(func.sum(DebtRecord.amount)))
            payments_total = await session.scalar(select(func.sum(PaymentRecord.amount)))
            if (
                (entries_total or Decimal("0.00")) != expected_report["entries_amount_rupees"]
                or (debts_total or Decimal("0.00")) != expected_report["debts_amount_rupees"]
                or int(payments_total or 0) != expected_report["payments_amount_paise"]
            ):
                raise ImportValidationError(
                    "PostgreSQL monetary totals do not match Atlas; transaction rolled back"
                )


def _print_report(report: dict[str, Any], *, applied: bool = False):
    printable = {
        "mode": "applied" if applied else "dry-run",
        "counts": report["counts"],
        "entries_amount_rupees": str(report["entries_amount_rupees"]),
        "debts_amount_rupees": str(report["debts_amount_rupees"]),
        "payments_amount_paise": report["payments_amount_paise"],
        "rounding_count": report["rounding_count"],
        "rounding_samples": report["rounding_samples"],
        "errors": report["errors"],
        "error_count": report["error_count"],
        "unexpected_collections": report["unexpected_collections"],
    }
    print(json.dumps(printable, indent=2))


async def run_import(args):
    if not settings.ATLAS_MONGO_URL:
        raise RuntimeError("ATLAS_MONGO_URL must be configured")
    if args.apply and not args.confirm_source_backup:
        raise RuntimeError(
            "--apply requires --confirm-source-backup; verify a restorable Atlas backup first"
        )
    if args.apply and not args.confirm_source_quiesced:
        raise RuntimeError(
            "--apply requires --confirm-source-quiesced; pause Atlas writes for a consistent cutover"
        )

    client = AsyncIOMotorClient(settings.ATLAS_MONGO_URL)
    try:
        atlas = client[settings.ATLAS_DB_NAME]
        report = await _source_preflight(atlas, args.default_user_id)
        if report["rounding_count"] and not args.allow_rounding:
            report["error_count"] += report["rounding_count"]
            if len(report["errors"]) < 20:
                report["errors"].append({
                    "collection": "rupee amounts",
                    "document_id": "",
                    "error": "values require rounding to two decimal places; review and rerun with --allow-rounding",
                })
        if report["unexpected_collections"]:
            report["error_count"] += len(report["unexpected_collections"])
            if len(report["errors"]) < 20:
                report["errors"].append({
                    "collection": "database",
                    "document_id": "",
                    "error": "unexpected collections must be mapped before import",
                })

        _print_report(report)
        if report["error_count"]:
            return 2
        if not args.apply:
            return 0

        await db.connect()
        try:
            await _import_source(
                atlas,
                report,
                args.allow_rounding,
                args.default_user_id,
            )
        finally:
            await db.close()
        _print_report(report, applied=True)
        return 0
    finally:
        client.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Import into an empty PostgreSQL database (default is a read-only dry run)",
    )
    parser.add_argument(
        "--confirm-source-quiesced",
        action="store_true",
        help="Confirm Atlas writes are paused for the complete preflight and import",
    )
    parser.add_argument(
        "--confirm-source-backup",
        action="store_true",
        help="Confirm a restorable Atlas backup has been verified",
    )
    parser.add_argument(
        "--allow-rounding",
        action="store_true",
        help="Explicitly allow rupee values that must be rounded to two decimal places",
    )
    parser.add_argument(
        "--default-user-id",
        help="Explicitly assign ownerless entries/categories/debts/subscriptions/payments to this imported Firebase UID",
    )
    args = parser.parse_args()
    try:
        raise SystemExit(asyncio.run(run_import(args)))
    except Exception as exc:
        print(f"Import aborted: {exc}", file=sys.stderr)
        raise SystemExit(1) from exc


if __name__ == "__main__":
    main()
