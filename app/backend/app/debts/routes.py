from fastapi import APIRouter, Depends, HTTPException
from typing import List, Optional, Literal
from pydantic import BaseModel, ConfigDict, Field, StringConstraints, field_validator, model_validator
from typing import Annotated

PersonName = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]
from datetime import datetime, timedelta, timezone

IST = timezone(timedelta(hours=5, minutes=30))
from datetime import date
import re
import uuid
from sqlalchemy import func, select

from app.auth.firebase import get_current_user, CurrentUser
from app.core.db import db
from app.core.models import DebtRecord, EntryRecord, UserRecord, row_to_dict
from app.core.money import parse_rupees, validate_rupee_amount
from app.subscriptions.checker import user_has_premium_access

router = APIRouter(prefix="/api/debts", tags=["debts"])

# ── Models ─────────────────────────────────────────────────────────────────────

_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")

def _check_date_str(v: str) -> str:
    if not _DATE_RE.match(v):
        raise ValueError("date must be in YYYY-MM-DD format")
    try:
        parsed = datetime.strptime(v, "%Y-%m-%d")
    except ValueError:
        raise ValueError("date is not a valid calendar date")
    if not 1900 <= parsed.year <= 2100:
        raise ValueError("date must be between 1900 and 2100")
    return v

def _check_positive_amount(v: float) -> float:
    return validate_rupee_amount(v)

class Debt(BaseModel):
    model_config = ConfigDict(extra="ignore")
    id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    user_id: str
    person_name: str
    amount: float
    type: Literal["to_pay", "to_collect"]
    expected_date: str
    note: Optional[str] = ""
    status: Literal["pending", "settled"] = "pending"
    settled_at: Optional[str] = None
    created_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())

class DebtCreate(BaseModel):
    person_name: PersonName
    amount: float
    type: Literal["to_pay", "to_collect"]
    expected_date: str
    note: Optional[str] = Field(default="", max_length=500)

    _validate_date = field_validator("expected_date")(_check_date_str)
    _validate_amount = field_validator("amount")(_check_positive_amount)

class DebtUpdate(BaseModel):
    person_name: Optional[PersonName] = None
    amount: Optional[float] = None
    type: Optional[Literal["to_pay", "to_collect"]] = None
    expected_date: Optional[str] = None
    note: Optional[str] = Field(default=None, max_length=500)

    @field_validator("expected_date")
    @classmethod
    def _validate_date(cls, v):
        return _check_date_str(v) if v is not None else v

    @field_validator("amount")
    @classmethod
    def _validate_amount(cls, v):
        return _check_positive_amount(v) if v is not None else v

class DebtSettle(BaseModel):
    generate_entry: bool = True
    scope: Literal["personal", "business"] = "personal"
    category: Optional[str] = Field(default=None, max_length=60)

    # model-level: a field validator never runs when category is omitted (default None)
    @model_validator(mode="after")
    def _require_category_when_generating_entry(self):
        if self.generate_entry and not (self.category or "").strip():
            raise ValueError("category is required when generating a matching entry")
        return self

# ── Routes ─────────────────────────────────────────────────────────────────────

@router.get("", response_model=List[Debt])
async def get_debts(current_user: CurrentUser = Depends(get_current_user)):
    async with db.session() as session:
        records = (
            await session.scalars(
                select(DebtRecord)
                .where(DebtRecord.user_id == current_user.firebase_uid)
                .order_by(DebtRecord.created_at.desc())
                .limit(1000)
            )
        ).all()
    return [row_to_dict(record) for record in records]

@router.post("", response_model=Debt)
async def create_debt(
    req: DebtCreate,
    current_user: CurrentUser = Depends(get_current_user),
):
    # Free users can have up to 5 active debts
    debt = DebtRecord(
        id=str(uuid.uuid4()),
        user_id=current_user.firebase_uid,
        person_name=req.person_name,
        amount=parse_rupees(req.amount),
        debt_type=req.type,
        expected_date=date.fromisoformat(req.expected_date),
        note=req.note or "",
        status="pending",
        created_at=datetime.now(timezone.utc),
    )
    async with db.session() as session:
        async with session.begin():
            user = await session.scalar(
                select(UserRecord)
                .where(UserRecord.firebase_uid == current_user.firebase_uid)
                .with_for_update()
            )
            if not user:
                raise HTTPException(status_code=404, detail="User not found")
            is_premium = user_has_premium_access(row_to_dict(user))
            if not is_premium:
                count = await session.scalar(
                    select(func.count())
                    .select_from(DebtRecord)
                    .where(
                        DebtRecord.user_id == current_user.firebase_uid,
                        DebtRecord.status == "pending",
                    )
                )
                if count >= 5:
                    raise HTTPException(status_code=403, detail="Free plan allows a maximum of 5 pending IOUs. Please upgrade to Premium or settle existing IOUs.")
            session.add(debt)
    return row_to_dict(debt)

@router.put("/{debt_id}", response_model=Debt)
async def update_debt(
    debt_id: str,
    req: DebtUpdate,
    current_user: CurrentUser = Depends(get_current_user)
):
    update_data = {k: v for k, v in req.model_dump().items() if v is not None}
    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")
        
    async with db.session() as session:
        debt = await session.scalar(
            select(DebtRecord).where(
                DebtRecord.id == debt_id,
                DebtRecord.user_id == current_user.firebase_uid,
            )
        )
        if not debt:
            raise HTTPException(status_code=404, detail="Debt not found")
        for key, value in update_data.items():
            if key == "type":
                debt.debt_type = value
            elif key == "expected_date":
                debt.expected_date = date.fromisoformat(value)
            elif key == "amount":
                debt.amount = parse_rupees(value)
            else:
                setattr(debt, key, value)
        await session.commit()
        return row_to_dict(debt)

@router.delete("/{debt_id}")
async def delete_debt(
    debt_id: str,
    current_user: CurrentUser = Depends(get_current_user)
):
    async with db.session() as session:
        debt = await session.scalar(
            select(DebtRecord).where(
                DebtRecord.id == debt_id,
                DebtRecord.user_id == current_user.firebase_uid,
            )
        )
        if not debt:
            raise HTTPException(status_code=404, detail="Debt not found")
        await session.delete(debt)
        await session.commit()
    return {"status": "ok"}

@router.post("/{debt_id}/settle")
async def settle_debt(
    debt_id: str,
    req: DebtSettle,
    current_user: CurrentUser = Depends(get_current_user)
):
    async with db.session() as session:
        debt = await session.scalar(
            select(DebtRecord)
            .where(
                DebtRecord.id == debt_id,
                DebtRecord.user_id == current_user.firebase_uid,
            )
            .with_for_update()
        )
        if not debt:
            raise HTTPException(status_code=404, detail="Debt not found")
        if debt.status == "settled":
            raise HTTPException(status_code=400, detail="Debt is already settled")

        now = datetime.now(timezone.utc)
        debt.status = "settled"
        debt.settled_at = now
        entry = None
        if req.generate_entry:
            entry_type = "expense" if debt.debt_type == "to_pay" else "income"
            action = "Paid" if debt.debt_type == "to_pay" else "Collected from"
            note = f"{action} {debt.person_name} - {debt.note}".strip()
            entry_record = EntryRecord(
                id=str(uuid.uuid4()),
                user_id=current_user.firebase_uid,
                entry_date=datetime.now(IST).date(),  # user-facing day is IST, server is UTC
                amount=debt.amount,
                entry_type=entry_type,
                scope=req.scope,
                category=req.category,
                note=note,
            )
            session.add(entry_record)
            entry = row_to_dict(entry_record)

        await session.commit()
        return {"debt": row_to_dict(debt), "entry": entry}
