import asyncio
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from typing import Optional
from datetime import datetime, timezone, timedelta
from sqlalchemy import delete, func, select, update as sql_update
from sqlalchemy.ext.asyncio import AsyncSession
from firebase_admin import auth as firebase_auth
from app.auth.firebase import get_current_user, CurrentUser, require_verified_email
from app.core.db import db
from app.core.models import (
    CategoryRecord,
    DebtRecord,
    EntryRecord,
    PaymentRecord,
    PromoCodeRecord,
    SubscriptionRecord,
    UserRecord,
    row_to_dict,
)
import logging
import uuid

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/users", tags=["users"])

TRIAL_DAYS = 180  # 6 months

def generate_default_categories(user_id: str):
    incomes = ["Salary", "Business Income", "Investment", "Other"]
    expenses = ["Food", "Travel", "Shopping", "Bills", "Health", "Education", "Other"]
    
    docs = []
    for name in incomes:
        docs.append(CategoryRecord(id=str(uuid.uuid4()), user_id=user_id, name=name, category_type="income", is_preset=True))
    for name in expenses:
        docs.append(CategoryRecord(id=str(uuid.uuid4()), user_id=user_id, name=name, category_type="expense", is_preset=True))
    return docs

class SyncRequest(BaseModel):
    # Limits mirror the users table columns so oversize input is a 422, not a 500.
    name: Optional[str] = Field(default=None, max_length=200)
    profile_picture: Optional[str] = Field(default=None, max_length=2048)
    phone: Optional[str] = Field(default=None, max_length=40)
    provider: Optional[str] = Field(default=None, max_length=40)
    promo_code: Optional[str] = Field(default=None, max_length=80)


async def apply_promo_code(
    user: dict,
    promo_code: Optional[str],
    now: datetime,
    session: AsyncSession,
) -> tuple[dict, Optional[str]]:
    """Apply a valid promo code to a user.

    Returns (update_dict, status). status is None if no code was submitted,
    otherwise one of "applied", "already_used", "invalid", "exhausted" — the
    caller surfaces this so redeemers of a capacity-limited code (see
    `max_redemptions` below) see "this offer has ended" rather than a generic
    invalid-code message once the real cap is hit.
    """
    if not promo_code or not promo_code.strip():
        return {}, None
    if user.get("promo_used"):
        return {}, "already_used"

    code = promo_code.strip().upper()
    promo = await session.scalar(
        select(PromoCodeRecord)
        .where(PromoCodeRecord.code == code, PromoCodeRecord.active.is_(True))
        .with_for_update()
    )
    if promo is None:
        return {}, "invalid"

    if promo.max_redemptions is not None:
        # Atomically claim one of the limited slots so two concurrent
        # redemptions can't both claim the final available redemption.
        result = await session.execute(
            sql_update(PromoCodeRecord)
            .where(
                PromoCodeRecord.code == code,
                PromoCodeRecord.active.is_(True),
                PromoCodeRecord.redeemed_count < PromoCodeRecord.max_redemptions,
            )
            .values(redeemed_count=PromoCodeRecord.redeemed_count + 1)
            .returning(PromoCodeRecord.code)
        )
        if result.scalar_one_or_none() is None:
            return {}, "exhausted"

    plan = promo.plan or "monthly"
    update = {
        "plan": plan,
        "subscription_status": "active",
        "promo_used": True,
        "promo_code": code,
    }
    if plan in ("lifetime", "lifetimefree"):
        # Lifetime plans never expire — has_premium_access() grants access
        # purely off `plan`, no expiry date needed or shown.
        update["subscription_expiry"] = None
        update["promo_expiry"] = None
    else:
        days = int(promo.days or 30)
        end = now + timedelta(days=days)
        update["subscription_expiry"] = end
        update["promo_expiry"] = end
    return update, "applied"


@router.post("/sync")
async def sync_user(body: Optional[SyncRequest] = None, current_user: CurrentUser = Depends(get_current_user)):
    now = datetime.now(timezone.utc)
    promo_status = None
    async with db.session() as session:
        async with session.begin():
            if session.bind.dialect.name == "postgresql":
                await session.execute(
                    select(
                        func.pg_advisory_xact_lock(
                            func.hashtextextended(current_user.firebase_uid, 0)
                        )
                    )
                )
            user_record = await session.scalar(
                select(UserRecord)
                .where(UserRecord.firebase_uid == current_user.firebase_uid)
                .with_for_update()
            )
            if user_record is None:
                user = {
                    "firebase_uid": current_user.firebase_uid,
                    "email": current_user.email,
                    "name": body.name if body and body.name else "",
                    "profile_picture": body.profile_picture if body and body.profile_picture else "",
                    "phone": body.phone if body and body.phone else "",
                    "provider": body.provider if body and body.provider else "",
                    "created_at": now,
                    "updated_at": now,
                    "last_active": now,
                    "plan": "trial",
                    "subscription_status": "trial",
                    "trial_start": now,
                    "trial_end": now + timedelta(days=TRIAL_DAYS),
                    "subscription_expiry": None,
                }
                promo_updates, promo_status = await apply_promo_code(
                    user, body.promo_code if body else None, now, session
                )
                user.update(promo_updates)
                user_record = UserRecord(**user)
                session.add(user_record)
                # Categories reference users.firebase_uid: write the user row first,
                # or Postgres rejects the preset categories with an FK violation.
                await session.flush()
                session.add_all(generate_default_categories(current_user.firebase_uid))
            else:
                user = row_to_dict(user_record)
                updates = {"last_active": now}
                if body:
                    if body.name and not user_record.name:
                        updates["name"] = body.name
                    if body.profile_picture and not user_record.profile_picture:
                        updates["profile_picture"] = body.profile_picture
                    if body.phone and not user_record.phone:
                        updates["phone"] = body.phone

                promo_updates, promo_status = await apply_promo_code(
                    user, body.promo_code if body else None, now, session
                )
                updates.update(promo_updates)

                existing_plan = user_record.plan
                if (
                    not user_record.trial_start
                    and not user_record.trial_end
                    and existing_plan not in ("monthly", "yearly", "lifetime", "lifetimefree")
                ):
                    updates.update(
                        plan="trial",
                        subscription_status="trial",
                        trial_start=now,
                        trial_end=now + timedelta(days=TRIAL_DAYS),
                        subscription_expiry=None,
                    )

                updates["updated_at"] = now
                for key, value in updates.items():
                    setattr(user_record, key, value)

            await session.flush()
            result = row_to_dict(user_record)
    if promo_status:
        result["promo_status"] = promo_status
    return result

async def purge_and_delete_user(uid: str) -> None:
    """Permanently delete a user's account and every piece of associated data.

    Shared by the self-service DELETE /me endpoint and the inactivity purge
    script (deactivate_inactive_users.py) so both paths purge the exact same
    set of collections — a list that would otherwise drift out of sync as new
    user-scoped collections get added.

    Best-effort on the Razorpay cancellation (a stuck gateway shouldn't block
    a deletion) but the local data purge and Firebase identity removal must
    both succeed, or callers can't rely on this claiming the account is gone
    when the person could still log back in.
    """
    async with db.session() as session:
        sub = await session.scalar(
            select(SubscriptionRecord)
            .where(SubscriptionRecord.user_id == uid)
            .order_by(SubscriptionRecord.created_at.desc())
        )
    if sub and sub.razorpay_subscription_id and sub.status not in ("cancelled", "completed"):
        try:
            from app.payments.routes import get_rzp_client
            client = get_rzp_client()
            if client:
                client.subscription.cancel(sub.razorpay_subscription_id)
        except Exception as e:
            logger.error(f"Error cancelling subscription during account deletion for {uid}: {e}")

    # Remove the login first. If Firebase fails we stop with the data intact and
    # the user can retry; deleting data first let a failed Firebase call leave a
    # live login that /users/sync would turn into a brand-new 180-day trial.
    try:
        await asyncio.to_thread(firebase_auth.delete_user, uid)
    except firebase_auth.UserNotFoundError:
        pass

    async with db.session() as session:
        async with session.begin():
            await session.execute(delete(EntryRecord).where(EntryRecord.user_id == uid))
            await session.execute(delete(CategoryRecord).where(CategoryRecord.user_id == uid))
            await session.execute(delete(DebtRecord).where(DebtRecord.user_id == uid))
            await session.execute(delete(SubscriptionRecord).where(SubscriptionRecord.user_id == uid))
            await session.execute(delete(PaymentRecord).where(PaymentRecord.user_id == uid))
            await session.execute(delete(UserRecord).where(UserRecord.firebase_uid == uid))


@router.delete("/me")
async def delete_account(current_user: CurrentUser = Depends(get_current_user)):
    """Permanently delete the current user's account and all associated data."""
    try:
        await purge_and_delete_user(current_user.firebase_uid)
    except Exception as e:
        logger.error(f"Error deleting Firebase auth user {current_user.firebase_uid}: {e}")
        raise HTTPException(status_code=500, detail="We couldn't delete your account right now. Your data is unchanged; please try again or contact support.")

    return {"ok": True}


@router.put("/profile")
async def update_profile(body: SyncRequest, current_user: CurrentUser = Depends(require_verified_email)):
    async with db.session() as session:
        user = await session.scalar(
            select(UserRecord).where(UserRecord.firebase_uid == current_user.firebase_uid)
        )
        if not user:
            raise HTTPException(status_code=404, detail="User not found")
        if body.name is not None:
            user.name = body.name
        if body.profile_picture is not None:
            user.profile_picture = body.profile_picture
        if body.phone is not None:
            user.phone = body.phone
        user.updated_at = datetime.now(timezone.utc)
        await session.commit()
        return row_to_dict(user)

