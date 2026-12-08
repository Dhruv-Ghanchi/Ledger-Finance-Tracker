import asyncio
import razorpay
from razorpay.errors import SignatureVerificationError
from fastapi import APIRouter, Depends, HTTPException, Request, Header
from pydantic import BaseModel
from typing import Any, Callable, Literal, Optional
from datetime import datetime, timedelta, timezone
import uuid
import json
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from app.core.config import settings
from app.auth.firebase import CurrentUser, require_verified_email
from app.core.db import db
from app.core.models import PaymentRecord, SubscriptionRecord, UserRecord, row_to_dict
import logging

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/payments", tags=["payments"])

def get_rzp_client():
    if not settings.RAZORPAY_KEY_ID or not settings.RAZORPAY_KEY_SECRET:
        return None
    return razorpay.Client(auth=(settings.RAZORPAY_KEY_ID, settings.RAZORPAY_KEY_SECRET))


async def _gateway_call(
    operation: str,
    function: Callable[..., Any],
    *args: Any,
    **kwargs: Any,
) -> Any:
    try:
        return await asyncio.to_thread(function, *args, **kwargs)
    except Exception as exc:
        logger.exception("Razorpay %s request failed", operation)
        raise HTTPException(
            status_code=502,
            detail="Payment provider request failed. Please try again.",
        ) from exc


def verify_webhook_signature(body: bytes, signature: Optional[str]) -> None:
    client = get_rzp_client()
    if not client or not settings.RAZORPAY_WEBHOOK_SECRET:
        raise HTTPException(status_code=503, detail="Payment webhook is not configured")
    if not signature:
        raise HTTPException(status_code=400, detail="Missing signature")

    try:
        client.utility.verify_webhook_signature(
            body.decode("utf-8"), signature, settings.RAZORPAY_WEBHOOK_SECRET
        )
    except SignatureVerificationError as exc:
        raise HTTPException(status_code=400, detail="Invalid signature") from exc


async def record_payment(session, payment_doc: dict) -> None:
    payment_id = payment_doc.get("razorpay_payment_id")
    if not payment_id:
        return

    created_at = payment_doc.get("created_at") or datetime.now(timezone.utc)
    if isinstance(created_at, str):
        created_at = datetime.fromisoformat(created_at)
    values = {
        "id": payment_doc["id"],
        "user_id": payment_doc["user_id"],
        "razorpay_payment_id": payment_id,
        "razorpay_subscription_id": payment_doc.get("razorpay_subscription_id"),
        "plan": payment_doc.get("plan"),
        "amount": int(payment_doc.get("amount", 0)),
        "status": payment_doc.get("status", "captured"),
        "created_at": created_at,
    }
    dialect = session.bind.dialect.name
    insert = pg_insert if dialect == "postgresql" else sqlite_insert if dialect == "sqlite" else None
    if insert is not None:
        statement = insert(PaymentRecord).values(**values)
        statement = statement.on_conflict_do_update(
            index_elements=[PaymentRecord.razorpay_payment_id],
            # A later event (e.g. payment.captured) must not blank fields an
            # earlier one filled (plan, subscription id).
            set_={key: value for key, value in values.items() if key != "id" and value is not None},
        )
        await session.execute(statement)
        return

    existing = await session.scalar(
        select(PaymentRecord).where(PaymentRecord.razorpay_payment_id == payment_id)
    )
    if existing is None:
        session.add(PaymentRecord(**values))
    else:
        for key, value in values.items():
            if key != "id" and value is not None:
                setattr(existing, key, value)


def _ts(value) -> Optional[datetime]:
    return datetime.fromtimestamp(value, tz=timezone.utc) if value else None


def _aware(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is not None and dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


# Razorpay statuses after which a subscription can no longer charge.
TERMINAL_STATUSES = ("cancelled", "halted", "completed", "expired")
# Statuses that mean a checkout was paid / a mandate is set up.
LIVE_STATUSES = ("authenticated", "active", "pending")


async def _is_latest_subscription(session, subscription: SubscriptionRecord) -> bool:
    # A checkout that was opened but never paid ("created") doesn't replace the
    # subscription the user is actually paying on; otherwise an abandoned
    # checkout would make us ignore that subscription's cancel/halt events.
    latest = await session.scalar(
        select(SubscriptionRecord)
        .where(
            SubscriptionRecord.user_id == subscription.user_id,
            (SubscriptionRecord.status != "created") | (SubscriptionRecord.id == subscription.id),
        )
        .order_by(SubscriptionRecord.created_at.desc())
        .limit(1)
    )
    return latest is None or latest.id == subscription.id


async def apply_subscription_state(session, subscription: SubscriptionRecord, sub_data: dict, event: Optional[str] = None) -> None:
    """Copy a Razorpay subscription entity onto our records.

    Only Razorpay data (from a signed webhook or fetched with our secret key)
    ever reaches here, so access is granted only for confirmed payments.
    """
    status = sub_data.get("status")
    start, end = _ts(sub_data.get("current_start")), _ts(sub_data.get("current_end"))
    subscription.status = status
    if start:
        subscription.start_date = start
    if end:
        subscription.expiry_date = end

    user = await session.get(UserRecord, subscription.user_id)
    if not user:
        return
    current_expiry = _aware(user.subscription_expiry)
    if status == "active" and end:
        user.plan = subscription.plan or "monthly"
        user.subscription_status = "active"
        # Webhooks can arrive late or out of order: never shorten paid time.
        if current_expiry is None or end > current_expiry:
            user.subscription_expiry = end
    elif status in TERMINAL_STATUSES or event in (
        "subscription.cancelled", "subscription.halted", "subscription.completed"
    ):
        # A cancel/halt for an older subscription must not cut off a newer one
        # the user has since bought.
        if not await _is_latest_subscription(session, subscription):
            return
        user.subscription_status = status
        if status == "halted":
            # Renewal failed after all retries: no payment, no access.
            user.subscription_expiry = min(filter(None, [current_expiry, datetime.now(timezone.utc)]))
        elif end and (current_expiry is None or end > current_expiry):
            user.subscription_expiry = end


class CreateSubscriptionRequest(BaseModel):
    plan: Literal["monthly", "yearly"]

@router.post("/subscribe")
async def create_subscription(body: CreateSubscriptionRequest, current_user: CurrentUser = Depends(require_verified_email)):
    async with db.session() as session:
        user = await session.scalar(
            select(UserRecord).where(UserRecord.firebase_uid == current_user.firebase_uid)
        )
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    # Never start a second paid subscription on top of a live one.
    if user.plan in ("lifetime", "lifetimefree"):
        raise HTTPException(status_code=409, detail="You already have lifetime access")
    expiry = user.subscription_expiry
    if expiry is not None and expiry.tzinfo is None:
        expiry = expiry.replace(tzinfo=timezone.utc)
    now = datetime.now(timezone.utc)
    if user.subscription_status == "active" and expiry and expiry > now:
        raise HTTPException(status_code=409, detail="You already have an active subscription")
    async with db.session() as session:
        latest = await session.scalar(
            select(SubscriptionRecord)
            .where(SubscriptionRecord.user_id == current_user.firebase_uid)
            .order_by(SubscriptionRecord.created_at.desc())
            .limit(1)
        )
    if latest and latest.status in LIVE_STATUSES:
        # Paid but not yet confirmed by Razorpay: a second checkout would bill twice.
        raise HTTPException(
            status_code=409,
            detail="Your last payment is still being confirmed. Please wait a minute and refresh.",
        )

    plan_id =settings.RAZORPAY_PLAN_MONTHLY if body.plan == "monthly" else settings.RAZORPAY_PLAN_YEARLY
    if not plan_id:
        raise HTTPException(status_code=503, detail="Subscription plan is not configured")

    client = get_rzp_client()
    if not client:
        raise HTTPException(status_code=503, detail="Payment processing is not configured")
        
    customer_id = user.razorpay_customer_id
    if not customer_id:
        customer = await _gateway_call(
            "customer creation",
            client.customer.create,
            {
                "name": user.name or "User",
                "email": user.email,
                "notes": {"firebase_uid": current_user.firebase_uid}
            },
        )
        customer_id = customer.get("id")
        if not customer_id:
            raise HTTPException(status_code=502, detail="Payment provider returned an invalid customer")
        async with db.session() as session:
            user_record = await session.get(UserRecord, current_user.firebase_uid)
            if user_record is None:
                raise HTTPException(status_code=404, detail="User not found")
            user_record.razorpay_customer_id = customer_id
            await session.commit()

    sub_request = {
        "plan_id": plan_id,
        "customer_id": customer_id,
        # Ten years of renewals either way (Razorpay requires a finite count).
        "total_count": 120 if body.plan == "monthly" else 10,
        "notes": {"firebase_uid": current_user.firebase_uid, "plan": body.plan},
    }
    if user.subscription_status == "cancelled" and expiry and expiry > now + timedelta(minutes=5):
        # Still inside a paid period: start billing when it ends, not today.
        sub_request["start_at"] = int(expiry.timestamp())
    sub = await _gateway_call("subscription creation", client.subscription.create, sub_request)
    subscription_id = sub.get("id")
    if not subscription_id:
        raise HTTPException(status_code=502, detail="Payment provider returned an invalid subscription")

    async with db.session() as session:
        session.add(
            SubscriptionRecord(
                id=str(uuid.uuid4()),
                user_id=current_user.firebase_uid,
                razorpay_customer_id=customer_id,
                razorpay_subscription_id=subscription_id,
                plan=body.plan,
                status=sub.get("status", "created"),
            )
        )
        await session.commit()

    # The client opens checkout with the key we hand it, so web/mobile can never
    # be built against a different Razorpay mode (test vs live) than the server.
    return {"subscription_id": subscription_id, "key_id": settings.RAZORPAY_KEY_ID}


class VerifyPaymentRequest(BaseModel):
    razorpay_payment_id: str
    razorpay_subscription_id: str
    razorpay_signature: str


@router.post("/verify")
async def verify_payment(body: VerifyPaymentRequest, current_user: CurrentUser = Depends(require_verified_email)):
    """Called by the app right after checkout so access starts without waiting
    for the webhook. Checks Razorpay's checkout signature, then fetches the
    subscription from Razorpay itself: nothing the client sends is trusted
    for the plan, status or dates.
    """
    client = get_rzp_client()
    if not client:
        raise HTTPException(status_code=503, detail="Payment processing is not configured")
    try:
        client.utility.verify_subscription_payment_signature({
            "razorpay_payment_id": body.razorpay_payment_id,
            "razorpay_subscription_id": body.razorpay_subscription_id,
            "razorpay_signature": body.razorpay_signature,
        })
    except SignatureVerificationError as exc:
        raise HTTPException(status_code=400, detail="Payment could not be verified") from exc

    async with db.session() as session:
        subscription = await session.scalar(
            select(SubscriptionRecord).where(
                SubscriptionRecord.razorpay_subscription_id == body.razorpay_subscription_id,
                SubscriptionRecord.user_id == current_user.firebase_uid,
            )
        )
    if not subscription:
        raise HTTPException(status_code=404, detail="Subscription not found")

    sub_data = await _gateway_call(
        "subscription fetch", client.subscription.fetch, body.razorpay_subscription_id
    )
    async with db.session() as session:
        subscription = await session.get(SubscriptionRecord, subscription.id)
        await apply_subscription_state(session, subscription, sub_data)
        await session.commit()
        user = await session.get(UserRecord, current_user.firebase_uid)
        return {
            "status": sub_data.get("status"),
            "active": sub_data.get("status") == "active",
            "plan": user.plan if user else None,
            "subscription_expiry": user.subscription_expiry.isoformat() if user and user.subscription_expiry else None,
        }

@router.get("/subscription")
async def get_subscription(current_user: CurrentUser = Depends(require_verified_email)):
    async with db.session() as session:
        sub = await session.scalar(
            select(SubscriptionRecord)
            .where(SubscriptionRecord.user_id == current_user.firebase_uid)
            .order_by(SubscriptionRecord.created_at.desc())
        )
    if not sub:
        return {"plan": "free", "status": "inactive"}
    result = row_to_dict(sub)
    result.pop("razorpay_customer_id", None)
    result.pop("razorpay_subscription_id", None)
    return result

@router.get("/history")
async def get_payment_history(current_user: CurrentUser = Depends(require_verified_email)):
    async with db.session() as session:
        payments = (
            await session.scalars(
                select(PaymentRecord)
                .where(PaymentRecord.user_id == current_user.firebase_uid)
                .order_by(PaymentRecord.created_at.desc())
                .limit(50)
            )
        ).all()
    return [row_to_dict(payment) for payment in payments]

@router.post("/cancel")
async def cancel_subscription(current_user: CurrentUser = Depends(require_verified_email)):
    async with db.session() as session:
        user = await session.scalar(
            select(UserRecord).where(UserRecord.firebase_uid == current_user.firebase_uid)
        )
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    
    async with db.session() as session:
        sub = await session.scalar(
            select(SubscriptionRecord)
            .where(
                SubscriptionRecord.user_id == current_user.firebase_uid,
                SubscriptionRecord.status.in_(LIVE_STATUSES),
            )
            .order_by(SubscriptionRecord.created_at.desc())
            .limit(1)
        )
    if not sub or not sub.razorpay_subscription_id:
        raise HTTPException(status_code=400, detail="No active subscription found")
    
    client = get_rzp_client()
    if not client:
        raise HTTPException(status_code=503, detail="Payment processing is not configured")
    
    cancelled_sub = await _gateway_call(
        "subscription cancellation",
        client.subscription.cancel,
        sub.razorpay_subscription_id,
        {"cancel_at_cycle_end": True},
    )
        
    current_end = cancelled_sub.get("current_end")
    expiry = (
        datetime.fromtimestamp(current_end, tz=timezone.utc).isoformat()
        if current_end
        else sub.expiry_date.isoformat() if sub.expiry_date else None
    )
    async with db.session() as session:
        subscription_record = await session.scalar(
            select(SubscriptionRecord).where(
                SubscriptionRecord.razorpay_subscription_id == sub.razorpay_subscription_id
            )
        )
        user_record = await session.get(UserRecord, current_user.firebase_uid)
        if subscription_record:
            subscription_record.status = cancelled_sub.get("status", sub.status)
            subscription_record.cancel_at_period_end = True
            if expiry:
                subscription_record.expiry_date = datetime.fromisoformat(expiry)
        if user_record and expiry:
            user_record.subscription_expiry = datetime.fromisoformat(expiry)
        await session.commit()

    return {
        "ok": True,
        "message": "Subscription will cancel at the end of the billing period.",
        "subscription_expiry": expiry,
    }

@router.post("/webhook")
async def razorpay_webhook(request: Request, x_razorpay_signature: str = Header(None)):
    body_bytes = await request.body()
    verify_webhook_signature(body_bytes, x_razorpay_signature)

    try:
        data = json.loads(body_bytes)
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise HTTPException(status_code=400, detail="Invalid JSON payload") from exc
        
    if not isinstance(data, dict):
        raise HTTPException(status_code=400, detail="Invalid JSON payload")

    event = data.get("event")
    payload = data.get("payload") or {}
    async with db.session() as session:
        if event in (
            "subscription.charged",
            "subscription.activated",
            "subscription.updated",
            "subscription.authenticated",
            "subscription.cancelled",
            "subscription.halted",
            "subscription.completed",
        ):
            sub_data = (payload.get("subscription") or {}).get("entity") or {}
            sub_id = sub_data.get("id")
            status = sub_data.get("status")
            if not sub_id or not status:
                raise HTTPException(status_code=400, detail="Invalid subscription event")

            subscription = await session.scalar(
                select(SubscriptionRecord)
                .where(SubscriptionRecord.razorpay_subscription_id == sub_id)
                .with_for_update()
            )
            if not subscription:
                logger.warning("Ignoring Razorpay event for unknown subscription %s", sub_id)
                return {"status": "ok"}

            uid = subscription.user_id
            plan = subscription.plan or "monthly"
            # Razorpay puts the charge in payload.payment.entity; the subscription
            # entity itself carries no payment id or amount.
            charge = (payload.get("payment") or {}).get("entity") or {}
            charge_id = charge.get("id") or sub_data.get("payment_id")
            if event == "subscription.charged" and charge_id:
                await record_payment(
                    session,
                    {
                        "id": str(uuid.uuid4()),
                        "user_id": uid,
                        "razorpay_payment_id": charge_id,
                        "razorpay_subscription_id": sub_id,
                        "plan": plan,
                        "amount": charge.get("amount", sub_data.get("amount", 0)),
                        "status": "captured",
                        "created_at": datetime.now(timezone.utc),
                    },
                )

            await apply_subscription_state(session, subscription, sub_data, event)

        elif event in ("payment.captured", "payment.failed"):
            payment_data = (payload.get("payment") or {}).get("entity") or {}
            payment_id = payment_data.get("id")
            if not payment_id:
                raise HTTPException(status_code=400, detail="Invalid payment event")

            sub_id = payment_data.get("subscription_id")
            subscription = (
                await session.scalar(
                    select(SubscriptionRecord).where(
                        SubscriptionRecord.razorpay_subscription_id == sub_id
                    )
                )
                if sub_id
                else None
            )
            uid = (
                subscription.user_id
                if subscription
                else (payment_data.get("notes") or {}).get("firebase_uid")
            )
            if uid and await session.get(UserRecord, uid):
                await record_payment(
                    session,
                    {
                        "id": str(uuid.uuid4()),
                        "user_id": uid,
                        "razorpay_payment_id": payment_id,
                        "razorpay_subscription_id": sub_id,
                        "amount": payment_data.get("amount", 0),
                        "status": "captured" if event == "payment.captured" else "failed",
                        "created_at": datetime.now(timezone.utc),
                    },
                )
            elif uid:
                logger.warning("Ignoring Razorpay payment for unknown user %s", uid)

        await session.commit()

    return {"status": "ok"}
