from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert

from app.core.config import settings
from app.core.db import db
from app.core.models import PromoCodeRecord
from fastapi import Depends
from app.auth.firebase import init_firebase, require_verified_email
from app.users.routes import router as users_router
from app.categories.routes import router as categories_router
from app.entries.routes import router as entries_router
from app.payments.routes import router as payments_router
from app.contact.routes import router as contact_router
from app.invoices.routes import router as invoices_router
from app.chat.routes import router as chat_router
from app.debts.routes import router as debts_router
import logging
import os

logging.basicConfig(level=logging.INFO, format='%(asctime)s - %(levelname)s - %(message)s')


def _cors_configuration(
    configured_origins: str,
    environment: str,
    vercel_url: str | None = None,
) -> tuple[list[str], str | None]:
    origins = [
        origin.strip().rstrip("/")
        for origin in configured_origins.split(",")
        if origin.strip()
    ]
    is_production = environment == "production"
    if not origins:
        if is_production:
            raise RuntimeError("CORS_ORIGINS must be configured in production")
        origins = ["*"]
    if is_production and "*" in origins:
        raise RuntimeError("CORS_ORIGINS must contain exact origins in production")
    if vercel_url:
        origins.append(f"https://{vercel_url}")

    allow_origin_regex = (
        None
        if is_production
        else r"^https?://.*\.(vercel\.app|onrender\.com)$"
    )
    return origins, allow_origin_regex


@asynccontextmanager
async def lifespan(_app: FastAPI):
    init_firebase()
    if settings.ENVIRONMENT == "production":
        key = settings.RAZORPAY_KEY_ID or ""
        if not key or not settings.RAZORPAY_WEBHOOK_SECRET:
            logging.error("Razorpay is not fully configured: payments and renewals will not work.")
        elif key.startswith("rzp_test_"):
            logging.error("RAZORPAY_KEY_ID is a TEST key in production: no real money will be collected.")
    await db.connect()
    try:
        await seed_promo_codes()
        yield
    finally:
        await db.close()


app = FastAPI(title="SaaS Finance Tracker API", lifespan=lifespan)

cors_origins, allow_origin_regex = _cors_configuration(
    settings.CORS_ORIGINS,
    settings.ENVIRONMENT,
    os.environ.get("VERCEL_URL"),
)

logging.getLogger("uvicorn.error").info(
    "CORS enabled: origins=%s regex=%s", cors_origins, allow_origin_regex
)

app.add_middleware(
    CORSMiddleware,
    allow_credentials=False,
    allow_origins=cors_origins,
    allow_methods=["*"],
    allow_headers=["*"],
    allow_origin_regex=allow_origin_regex,
)

LAUNCH_PROMO_CODE = "EARLYACCESS"  # rename freely; the cap below is what actually matters
LAUNCH_PROMO_MAX_REDEMPTIONS = 11

async def seed_promo_codes():
    """Seed promo codes (idempotent).

    - LIFETIMEFREE: handed out manually/selectively by us, one at a time — no cap.
    - EARLYACCESS (LAUNCH_PROMO_CODE): the public launch promo, capped at
      LAUNCH_PROMO_MAX_REDEMPTIONS total redemptions. Advertise this same
      number publicly — the cap is enforced atomically in apply_promo_code(),
      so once it's claimed, later redeemers get an honest "this offer has ended".
    """
    promo_codes = (
        {
            "code": "LIFETIMEFREE",
            "plan": "lifetimefree",
            "days": None,
            "active": True,
            "redeemed_count": 0,
            "extra_data": {},
        },
        {
            "code": LAUNCH_PROMO_CODE,
            "plan": "lifetimefree",
            "days": None,
            "active": True,
            "max_redemptions": LAUNCH_PROMO_MAX_REDEMPTIONS,
            "redeemed_count": 0,
            "extra_data": {},
        },
    )
    async with db.session() as session:
        async with session.begin():
            dialect = session.bind.dialect.name
            for values in promo_codes:
                insert = pg_insert if dialect == "postgresql" else sqlite_insert
                statement = insert(PromoCodeRecord).values(**values)
                statement = statement.on_conflict_do_nothing(
                    index_elements=[PromoCodeRecord.code]
                )
                result = await session.execute(statement)
                if result.rowcount:
                    logging.info("Seeded promo code: %s", values["code"])

# Feature routers need a verified email. Left open on purpose: users (sync and
# account deletion must work before verifying; /profile checks per route),
# payments (the Razorpay webhook has no user token; its user routes check
# per route) and contact (public form).
_verified = [Depends(require_verified_email)]
app.include_router(users_router)
app.include_router(categories_router, dependencies=_verified)
app.include_router(entries_router, dependencies=_verified)
app.include_router(payments_router)
app.include_router(contact_router)
app.include_router(invoices_router, dependencies=_verified)
app.include_router(chat_router, dependencies=_verified)
app.include_router(debts_router, dependencies=_verified)

@app.get("/")
@app.head("/")
async def root():
    return {"message": "Finance Tracker SaaS API"}


@app.get("/health/live", include_in_schema=False)
async def health_live():
    return {"status": "ok"}


@app.get("/health/ready", include_in_schema=False)
async def health_ready():
    try:
        async with db.session() as session:
            await session.execute(text("SELECT 1"))
    except (SQLAlchemyError, RuntimeError) as exc:
        logging.getLogger("uvicorn.error").warning(
            "Readiness check failed (%s)", type(exc).__name__
        )
        raise HTTPException(status_code=503, detail="Service unavailable") from exc
    return {"status": "ready"}
