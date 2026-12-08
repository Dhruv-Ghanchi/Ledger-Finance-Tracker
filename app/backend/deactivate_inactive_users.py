"""Warn, then delete, free accounts that have been inactive for 90 days.

Timeline for a free (trial / expired) account:
  day 76 of inactivity  -> warning email: "sign in within 14 days or your
                           account and data will be deleted"
  day 90+ of inactivity -> deleted, but only if that warning was actually
                           sent at least 14 days ago and the person has not
                           been active since it was sent.

Never deleted:
  - lifetime / lifetimefree / monthly / yearly plans
  - anyone whose subscription is active or cancelled-but-still-paid-up
  - anyone who has ever made a payment

"Active" means any authenticated API call (tracked in users.last_active, at
most every few hours), a /users/sync, or an entry dated inside the window.

If SMTP is not configured or a warning email fails, the user is not marked as
warned and therefore can never be deleted by this script.

Defaults to a dry run that only lists what would happen. Pass --confirm to
send the warning emails and delete the accounts that are due.
Run it once a day (cron / scheduled task); it is not run inside the API.
"""
import argparse
import asyncio
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select

from app.core.db import db
from app.core.email import send_email
from app.core.models import EntryRecord, PaymentRecord, UserRecord

WARN_AFTER_DAYS = 76
DELETE_AFTER_DAYS = 90
NOTICE_DAYS = DELETE_AFTER_DAYS - WARN_AFTER_DAYS  # 14

EXEMPT_PLANS = {"lifetime", "lifetimefree", "monthly", "yearly"}
EXEMPT_STATUSES = {"active", "cancelled"}


def _utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


@dataclass
class Candidate:
    uid: str
    email: str
    name: str
    plan: str
    subscription_status: str
    subscription_expiry: Optional[datetime]
    last_seen: datetime
    warned_at: Optional[datetime]
    has_paid: bool


def is_exempt(c: Candidate, now: datetime) -> bool:
    if c.has_paid or c.plan in EXEMPT_PLANS:
        return True
    expiry = _utc(c.subscription_expiry)
    return c.subscription_status in EXEMPT_STATUSES and expiry is not None and expiry > now


def decide(c: Candidate, now: datetime) -> str:
    """Return one of: exempt, active, warn, wait, delete."""
    if is_exempt(c, now):
        return "exempt"
    last_seen = _utc(c.last_seen)
    if now - last_seen < timedelta(days=WARN_AFTER_DAYS):
        return "active"
    warned_at = _utc(c.warned_at)
    # A warning sent before their latest activity no longer counts.
    if warned_at is None or warned_at < last_seen:
        return "warn"
    if now - warned_at >= timedelta(days=NOTICE_DAYS) and now - last_seen >= timedelta(days=DELETE_AFTER_DAYS):
        return "delete"
    return "wait"


def deletion_date(c: Candidate, now: datetime) -> date:
    due = max(now + timedelta(days=NOTICE_DAYS), _utc(c.last_seen) + timedelta(days=DELETE_AFTER_DAYS))
    return due.date()


def _warning_email(c: Candidate, delete_on: date) -> tuple[str, str, str]:
    name = (c.name or "").split(" ")[0] or "there"
    when = delete_on.strftime("%d %B %Y")
    subject = "Your Ledger account will be deleted soon"
    plain = (
        f"Hi {name},\n\n"
        f"You haven't used Ledger for a while. To protect your data we delete inactive free accounts.\n\n"
        f"If you don't sign in before {when}, your Ledger account and all of its entries, "
        f"categories and IOUs will be permanently deleted.\n\n"
        f"To keep your account, just sign in to the Ledger app or website once. "
        f"If you'd like a copy of your data first, use Export in the app.\n\n"
        f"If you no longer need Ledger, you don't have to do anything.\n\n"
        f"- The Ledger team"
    )
    html = (
        f"<p>Hi {name},</p>"
        f"<p>You haven't used Ledger for a while. To protect your data we delete inactive free accounts.</p>"
        f"<p><strong>If you don't sign in before {when}, your Ledger account and all of its entries, "
        f"categories and IOUs will be permanently deleted.</strong></p>"
        f"<p>To keep your account, just sign in to the Ledger app or website once. "
        f"If you'd like a copy of your data first, use Export in the app.</p>"
        f"<p>If you no longer need Ledger, you don't have to do anything.</p>"
        f"<p>- The Ledger team</p>"
    )
    return subject, plain, html


async def _load_candidates(now: datetime) -> list[Candidate]:
    cutoff = now - timedelta(days=WARN_AFTER_DAYS)
    latest_entry = (
        select(func.max(EntryRecord.entry_date))
        .where(EntryRecord.user_id == UserRecord.firebase_uid)
        .scalar_subquery()
    )
    has_paid = (
        select(PaymentRecord.id)
        .where(PaymentRecord.user_id == UserRecord.firebase_uid, PaymentRecord.status == "captured")
        .exists()
    )
    async with db.session() as session:
        rows = (
            await session.execute(
                select(UserRecord, latest_entry, has_paid).where(
                    func.coalesce(UserRecord.last_active, UserRecord.created_at) < cutoff,
                    UserRecord.plan.not_in(EXEMPT_PLANS),
                )
            )
        ).all()

    candidates = []
    for user, last_entry, paid in rows:
        seen = [_utc(user.last_active), _utc(user.created_at)]
        if last_entry is not None:
            seen.append(datetime.combine(last_entry, time.min, tzinfo=timezone.utc))
        candidates.append(
            Candidate(
                uid=user.firebase_uid,
                email=user.email or "",
                name=user.name or "",
                plan=user.plan or "",
                subscription_status=user.subscription_status or "",
                subscription_expiry=user.subscription_expiry,
                last_seen=max(d for d in seen if d is not None),
                warned_at=user.inactivity_warned_at,
                has_paid=bool(paid),
            )
        )
    return candidates


async def _mark_warned(uid: str, when: datetime) -> None:
    async with db.session() as session:
        user = await session.get(UserRecord, uid)
        if user is not None:
            user.inactivity_warned_at = when
            await session.commit()


async def run(confirm: bool, now: Optional[datetime] = None) -> dict:
    now = now or datetime.now(timezone.utc)
    candidates = await _load_candidates(now)
    plan = {"warn": [], "delete": [], "wait": []}
    for c in candidates:
        action = decide(c, now)
        if action in plan:
            plan[action].append(c)

    for action, label in (("warn", "to warn"), ("wait", "warned, waiting"), ("delete", "to delete")):
        print(f"{len(plan[action])} user(s) {label}:")
        for c in plan[action]:
            print(f"  - {c.email} (plan={c.plan}, last seen {c.last_seen.date()}, uid={c.uid})")

    result = {"warned": 0, "warn_failed": 0, "deleted": 0, "delete_failed": 0}
    if not confirm:
        print("\nDry run only: no emails sent, nothing deleted. Re-run with --confirm.")
        return result

    for c in plan["warn"]:
        if not c.email:
            result["warn_failed"] += 1
            print(f"  ! {c.uid} has no email address; not warned, so it won't be deleted")
            continue
        subject, plain, html = _warning_email(c, deletion_date(c, now))
        if await send_email(subject, c.email, plain, html):
            await _mark_warned(c.uid, now)
            result["warned"] += 1
        else:
            result["warn_failed"] += 1
            print(f"  ! Warning email to {c.email} failed; will retry next run")

    if plan["delete"]:
        from app.auth.firebase import init_firebase
        from app.users.routes import purge_and_delete_user

        init_firebase()
        for c in plan["delete"]:
            try:
                await purge_and_delete_user(c.uid)
                result["deleted"] += 1
            except Exception as e:
                result["delete_failed"] += 1
                print(f"  ! Failed to delete {c.email} ({c.uid}): {e}")

    print(
        f"\nWarned {result['warned']} ({result['warn_failed']} failed). "
        f"Deleted {result['deleted']} ({result['delete_failed']} failed)."
    )
    return result


async def _main(confirm: bool) -> None:
    await db.connect()
    try:
        await run(confirm)
    finally:
        await db.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--confirm", action="store_true", help="Send warnings and delete due accounts (default is a dry run).")
    args = parser.parse_args()
    asyncio.run(_main(confirm=args.confirm))
