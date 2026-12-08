import asyncio
import firebase_admin
from firebase_admin import credentials, auth
from fastapi import Header, HTTPException
from typing import Optional
from app.core.config import settings
import json
import logging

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
    def __init__(self, uid: str, email: str = None):
        self.firebase_uid = uid
        self.email = email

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
    return CurrentUser(uid=uid, email=email)
