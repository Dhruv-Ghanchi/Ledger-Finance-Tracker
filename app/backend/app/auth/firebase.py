import asyncio
import firebase_admin
from firebase_admin import credentials, auth
from fastapi import Header, HTTPException
from typing import Optional
from app.core.config import settings
import json
import logging
import time
from datetime import datetime, timezone

from fastapi import Depends
from sqlalchemy import update

logger = logging.getLogger(__name__)

def init_firebase():
    if not firebase_admin._apps:
        if not settings.FIREBASE_CREDENTIALS:
            if settings.ENVIRONMENT == "production":
                raise RuntimeError("FIREBASE_CREDENTIALS must be configured in production")
            logger.warning("FIREBASE_CREDENTIALS not set. Firebase Auth will fail.")
            return

        try:
            if settings.FIREBASE_CREDENTIALS.startswith("{"):
                cred_dict = json.loads(settings.FIREBASE_CREDENTIALS, strict=False)
                if "private_key" in cred_dict:
                    cred_dict["private_key"] = cred_dict["private_key"].replace("\\n", "\n")
                cred = credentials.Certificate(cred_dict)
            else:
                cred = credentials.Certificate(settings.FIREBASE_CREDENTIALS)
            firebase_admin.initialize_app(cred)
            logger.info("Firebase Admin initialized successfully.")
        except Exception as exc:
            logger.exception("Failed to initialize Firebase Admin")
            if settings.ENVIRONMENT == "production":
                raise RuntimeError("Firebase Admin initialization failed") from exc

class CurrentUser:
    def __init__(self, uid: str, email: str = None, email_verified: bool = True):
        self.firebase_uid = uid
        self.email = email
        # Defaults to True so code that builds a CurrentUser by hand (tests,
        # scripts) is not locked out; get_current_user always sets it from the token.
        self.email_verified = email_verified


# Last time we wrote users.last_active for a uid, so an active session costs
# one tiny UPDATE every few hours instead of one per request.
_ACTIVITY_TOUCH_SECONDS = 6 * 60 * 60
_last_touch: dict[str, float] = {}


async def _touch_last_active(uid: str) -> None:
    now = time.monotonic()
    if now - _last_touch.get(uid, -_ACTIVITY_TOUCH_SECONDS) < _ACTIVITY_TOUCH_SECONDS:
        return
    _last_touch[uid] = now
    try:
        from app.core.db import db
        from app.core.models import UserRecord

        async with db.session() as session:
            await session.execute(
                update(UserRecord)
                .where(UserRecord.firebase_uid == uid)
                .values(last_active=datetime.now(timezone.utc))
            )
            await session.commit()
    except Exception:
        # Activity tracking must never break a request.
        _last_touch.pop(uid, None)
        logger.warning("Could not update last_active", exc_info=True)


async def get_current_user(authorization: Optional[str] = Header(None)) -> CurrentUser:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Invalid or missing Authorization header")
    
    token = authorization.split("Bearer ")[1]

    try:
        decoded_token = await asyncio.to_thread(auth.verify_id_token, token)
    except Exception as exc:
        logger.warning("Firebase token verification failed (%s)", type(exc).__name__)
        raise HTTPException(status_code=401, detail="Invalid or expired token")

    uid = decoded_token.get("uid")
    email = decoded_token.get("email")
    if not uid:
        raise HTTPException(status_code=401, detail="Invalid token: missing uid")
    provider = (decoded_token.get("firebase") or {}).get("sign_in_provider")
    # Only email/password accounts can hold an address they don't own;
    # Google (and other federated) sign-ins are verified by the provider.
    email_verified = bool(decoded_token.get("email_verified")) or provider != "password"
    await _touch_last_active(uid)
    return CurrentUser(uid=uid, email=email, email_verified=email_verified)


async def require_verified_email(current_user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
    """Use on every route except sign-up sync, account deletion and contact.

    Stops someone from registering with another person's address and using
    the app (and its free trial) without proving they own it.
    """
    if settings.REQUIRE_EMAIL_VERIFICATION and not current_user.email_verified:
        raise HTTPException(status_code=403, detail="email_not_verified")
    return current_user
