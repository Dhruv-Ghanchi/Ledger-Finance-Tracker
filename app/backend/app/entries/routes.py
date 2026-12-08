from fastapi import APIRouter, Depends, Query, HTTPException, UploadFile, File
from fastapi.responses import StreamingResponse
from typing import List, Optional, Literal
from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator
from datetime import date, datetime, timezone
from decimal import Decimal
import uuid
import io
import csv
import re
import tempfile
import os
import asyncio
import logging
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment
from reportlab.lib import colors
from reportlab.lib.pagesizes import letter
from reportlab.platypus import SimpleDocTemplate, Table, TableStyle, Paragraph, Spacer
from reportlab.lib.styles import getSampleStyleSheet

import numpy as np
from sqlalchemy import select

from app.auth.firebase import get_current_user, CurrentUser
from app.subscriptions.checker import require_premium
from app.core.db import db
from app.core.money import json_numbers, parse_rupees, validate_rupee_amount
from app.core.models import EntryRecord, UserRecord, row_to_dict
from app.entries import importer, categorize
from app.core.models import CategoryRecord

logger = logging.getLogger(__name__)
IMPORT_MAX_BYTES = 10 * 1024 * 1024

router = APIRouter(prefix="/api", tags=["entries"])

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

class Entry(BaseModel):
    model_config = ConfigDict(extra="ignore")
    id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    user_id: str
    date: str
    amount: float
    type: Literal["income", "expense"]
    scope: Literal["personal", "business"]
    category: str = Field(min_length=1, max_length=60)
    note: Optional[str] = Field(default="", max_length=500)

    _validate_date = field_validator("date")(_check_date_str)
    _validate_amount = field_validator("amount")(_check_positive_amount)

class BulkConfirmRequest(BaseModel):
    entries: List[Entry]
    created_at: str = Field(default_factory=lambda: datetime.now(timezone.utc).isoformat())

class EntryCreate(BaseModel):
    date: str
    amount: float
    type: Literal["income", "expense"]
    scope: Literal["personal", "business"]
    category: str = Field(min_length=1, max_length=60)
    note: Optional[str] = Field(default="", max_length=500)

    _validate_date = field_validator("date")(_check_date_str)
    _validate_amount = field_validator("amount")(_check_positive_amount)

class EntryUpdate(BaseModel):
    date: Optional[str] = None
    amount: Optional[float] = None
    type: Optional[Literal["income", "expense"]] = None
    scope: Optional[Literal["personal", "business"]] = None
    category: Optional[str] = Field(default=None, min_length=1, max_length=60)
    note: Optional[str] = Field(default=None, max_length=500)

    @field_validator("date")
    @classmethod
    def _validate_date(cls, v):
        return _check_date_str(v) if v is not None else v

    @field_validator("amount")
    @classmethod
    def _validate_amount(cls, v):
        return _check_positive_amount(v) if v is not None else v

# ── Query builder ──────────────────────────────────────────────────────────────

def build_entries_query(
    user_id: str,
    year: Optional[int] = None,
    month: Optional[int] = None,
    fy_start: Optional[int] = None,
    scope: Optional[str] = None,
    type: Optional[str] = None,
):
    statement = select(EntryRecord).where(EntryRecord.user_id == user_id)
    if month is not None and year is None:
        raise HTTPException(status_code=422, detail="month requires year")
    if fy_start is not None and (year is not None or month is not None):
        raise HTTPException(status_code=422, detail="fy_start cannot be combined with year or month")
    if year is not None and month is not None:
        if year < 1 or year > 9998:
            raise HTTPException(status_code=422, detail="year is out of range")
        if month < 1 or month > 12:
            raise HTTPException(status_code=422, detail="month must be between 1 and 12")
        start = date(year, month, 1)
        end = date(year + (month == 12), month % 12 + 1, 1)
        statement = statement.where(EntryRecord.entry_date >= start, EntryRecord.entry_date < end)
    elif year is not None:
        if year < 1 or year > 9998:
            raise HTTPException(status_code=422, detail="year is out of range")
        statement = statement.where(
            EntryRecord.entry_date >= date(year, 1, 1),
            EntryRecord.entry_date < date(year + 1, 1, 1),
        )
    elif fy_start is not None:
        if fy_start < 1 or fy_start > 9998:
            raise HTTPException(status_code=422, detail="fy_start is out of range")
        statement = statement.where(
            EntryRecord.entry_date >= date(fy_start, 4, 1),
            EntryRecord.entry_date < date(fy_start + 1, 4, 1),
        )
    if scope:
        statement = statement.where(EntryRecord.scope == scope)
    if type:
        statement = statement.where(EntryRecord.entry_type == type)
    return statement


async def fetch_entry_docs(statement, order_by=None, limit: int = 100000):
    if order_by is not None:
        statement = statement.order_by(order_by)
    statement = statement.limit(limit)
    async with db.session() as session:
        records = (await session.scalars(statement)).all()
    return [row_to_dict(record) for record in records]


# ── CRUD routes ────────────────────────────────────────────────────────────────

@router.get("/entries", response_model=List[Entry])
async def list_entries(
    current_user: CurrentUser = Depends(get_current_user),
    year: Optional[int] = None,
    month: Optional[int] = None,
    fy_start: Optional[int] = None,
    scope: Optional[str] = None,
    type: Optional[str] = None,
    limit: int = Query(10000, ge=1, le=10000),
):
    statement = build_entries_query(current_user.firebase_uid, year, month, fy_start, scope, type)
    docs = await fetch_entry_docs(statement, EntryRecord.entry_date.desc(), limit)
    return [Entry(**d) for d in docs]

@router.post("/entries", response_model=Entry)
async def create_entry(body: EntryCreate, current_user: CurrentUser = Depends(get_current_user)):
    entry_record = EntryRecord(
        id=str(uuid.uuid4()),
        user_id=current_user.firebase_uid,
        entry_date=date.fromisoformat(body.date),
        amount=parse_rupees(body.amount),
        entry_type=body.type,
        scope=body.scope,
        category=body.category,
        note=body.note or "",
    )
    async with db.session() as session:
        session.add(entry_record)
        await session.commit()
    return Entry(**row_to_dict(entry_record))

@router.put("/entries/{entry_id}", response_model=Entry)
async def update_entry(
    entry_id: str,
    body: EntryUpdate,
    current_user: CurrentUser = Depends(get_current_user),
):
    updates = {k: v for k, v in body.model_dump().items() if v is not None}
    async with db.session() as session:
        entry_record = await session.scalar(
            select(EntryRecord).where(
                EntryRecord.id == entry_id,
                EntryRecord.user_id == current_user.firebase_uid,
            )
        )
        if not entry_record:
            raise HTTPException(status_code=404, detail="Not found")
        for key, value in updates.items():
            if key == "date":
                entry_record.entry_date = date.fromisoformat(value)
            elif key == "type":
                entry_record.entry_type = value
            elif key == "amount":
                entry_record.amount = parse_rupees(value)
            else:
                setattr(entry_record, key, value)
        await session.commit()
        return Entry(**row_to_dict(entry_record))

@router.delete("/entries/{entry_id}")
async def delete_entry(entry_id: str, current_user: CurrentUser = Depends(get_current_user)):
    async with db.session() as session:
        entry_record = await session.scalar(
            select(EntryRecord).where(
                EntryRecord.id == entry_id,
                EntryRecord.user_id == current_user.firebase_uid,
            )
        )
        if not entry_record:
            raise HTTPException(status_code=404, detail="Not found")
        await session.delete(entry_record)
        await session.commit()
    return {"ok": True}

# ── Summary routes ─────────────────────────────────────────────────────────────

@router.get("/summary/monthly")
async def monthly_summary(
    year: int = Query(...),
    month: int = Query(...),
    current_user: CurrentUser = Depends(get_current_user),
):
    statement = build_entries_query(current_user.firebase_uid, year=year, month=month)
    docs = await fetch_entry_docs(statement, limit=10000)
    result = {
        "personal": {"income": Decimal("0.00"), "expense": Decimal("0.00"), "by_category": {}},
        "business": {"income": Decimal("0.00"), "expense": Decimal("0.00"), "by_category": {}},
    }
    for d in docs:
        s = result[d["scope"]]
        amount = Decimal(str(d["amount"]))
        s[d["type"]] += amount
        key = d["category"]
        s["by_category"].setdefault(
            key, {"income": Decimal("0.00"), "expense": Decimal("0.00")}
        )
        s["by_category"][key][d["type"]] += amount
    for scope_key in ("personal", "business"):
        r = result[scope_key]
        r["net"] = r["income"] - r["expense"]
    totals = {
        "income": result["personal"]["income"] + result["business"]["income"],
        "expense": result["personal"]["expense"] + result["business"]["expense"],
    }
    totals["net"] = totals["income"] - totals["expense"]
    result["totals"] = totals
    return json_numbers(result)

@router.get("/summary/yearly")
async def yearly_summary(
    fy_start: int = Query(...),
    current_user: CurrentUser = Depends(get_current_user),
):
    statement = build_entries_query(current_user.firebase_uid, fy_start=fy_start)
    docs = await fetch_entry_docs(statement)
    months = []
    for i in range(12):
        m = ((3 + i) % 12) + 1
        y = fy_start if i < 9 else fy_start + 1
        months.append({"year": y, "month": m, "label": f"{y:04d}-{m:02d}"})

    per_month = {mm["label"]: {
        "personal_income": Decimal("0.00"), "personal_expense": Decimal("0.00"),
        "business_income": Decimal("0.00"), "business_expense": Decimal("0.00"),
    } for mm in months}

    for d in docs:
        label = d["date"][:7]
        if label not in per_month:
            continue
        key = f"{d['scope']}_{d['type']}"
        per_month[label][key] += Decimal(str(d["amount"]))

    rows = []
    for mm in months:
        row = {**mm, **per_month[mm["label"]]}
        row["personal_net"] = row["personal_income"] - row["personal_expense"]
        row["business_net"] = row["business_income"] - row["business_expense"]
        row["total_income"] = row["personal_income"] + row["business_income"]
        row["total_expense"] = row["personal_expense"] + row["business_expense"]
        row["total_net"] = row["total_income"] - row["total_expense"]
        rows.append(row)

    totals = {
        "personal_income": sum((r["personal_income"] for r in rows), Decimal("0.00")),
        "personal_expense": sum((r["personal_expense"] for r in rows), Decimal("0.00")),
        "business_income": sum((r["business_income"] for r in rows), Decimal("0.00")),
        "business_expense": sum((r["business_expense"] for r in rows), Decimal("0.00")),
    }
    totals["personal_net"] = totals["personal_income"] - totals["personal_expense"]
    totals["business_net"] = totals["business_income"] - totals["business_expense"]
    totals["total_income"] = totals["personal_income"] + totals["business_income"]
    totals["total_expense"] = totals["personal_expense"] + totals["business_expense"]
    totals["total_net"] = totals["total_income"] - totals["total_expense"]

    return {
        "fy_start": fy_start,
        "fy_label": f"FY {fy_start}-{str(fy_start+1)[-2:]}",
        "rows": json_numbers(rows),
        "totals": json_numbers(totals),
    }

# ── Export routes ──────────────────────────────────────────────────────────────

def build_range_query(
    user_id: str,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    scope: Optional[str] = None,
):
    statement = select(EntryRecord).where(EntryRecord.user_id == user_id)
    try:
        start = date.fromisoformat(start_date) if start_date else None
        end = date.fromisoformat(end_date) if end_date else None
    except ValueError as exc:
        raise HTTPException(status_code=422, detail="Dates must use YYYY-MM-DD format") from exc
    if start and end and start > end:
        raise HTTPException(status_code=422, detail="start_date must be on or before end_date")
    if start:
        statement = statement.where(EntryRecord.entry_date >= start)
    if end:
        statement = statement.where(EntryRecord.entry_date <= end)
    if scope:
        statement = statement.where(EntryRecord.scope == scope)
    return statement


def build_export_query(
    user_id: str,
    fy_start: Optional[int] = None,
    year: Optional[int] = None,
    month: Optional[int] = None,
    scope: Optional[str] = None,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
):
    if start_date or end_date:
        return build_range_query(user_id, start_date, end_date, scope)
    return build_entries_query(user_id, year, month, fy_start, scope)


def _build_xlsx_bytes(docs) -> bytes:
    wb = Workbook()
    ws = wb.active
    ws.title = "Entries"
    headers = ["Date", "Scope", "Type", "Category", "Amount (INR)", "Note"]
    ws.append(headers)
    header_font = Font(bold=True, color="FFFFFF")
    header_fill = PatternFill("solid", fgColor="09090B")
    for cell in ws[1]:
        cell.font = header_font
        cell.fill = header_fill
        cell.alignment = Alignment(horizontal="left")
    for d in docs:
        ws.append([d["date"], d["scope"], d["type"], d["category"], round(d["amount"], 2), d.get("note", "")])
    for col_letter, width in zip(["A", "B", "C", "D", "E", "F"], [14, 12, 12, 28, 16, 40]):
        ws.column_dimensions[col_letter].width = width
    stream = io.BytesIO()
    wb.save(stream)
    stream.seek(0)
    return stream.getvalue()


def _build_csv_bytes(docs) -> bytes:
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["Date", "Scope", "Type", "Category", "Amount (INR)", "Note"])
    for d in docs:
        w.writerow([d["date"], d["scope"], d["type"], d["category"], f'{d["amount"]:.2f}', d.get("note", "")])
    buf.seek(0)
    return buf.getvalue().encode("utf-8")


def _build_pdf_bytes(docs, scope: Optional[str] = None) -> bytes:
    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=letter, rightMargin=30, leftMargin=30, topMargin=30, bottomMargin=30)
    elements = []

    styles = getSampleStyleSheet()
    title = f"Finance Export"
    if scope:
        title += f" ({scope.capitalize()})"
    elements.append(Paragraph(title, styles['Title']))
    elements.append(Spacer(1, 20))

    data = [["Date", "Scope", "Type", "Category", "Amount (INR)", "Note"]]

    for d in docs:
        data.append([
            d["date"],
            d["scope"].capitalize(),
            d["type"].capitalize(),
            d["category"],
            f'{d["amount"]:.2f}',
            d.get("note", "")[:50]
        ])

    t = Table(data, colWidths=[70, 60, 60, 100, 80, 180])
    t.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor("#09090b")),
        ('TEXTCOLOR', (0, 0), (-1, 0), colors.whitesmoke),
        ('ALIGN', (0, 0), (-1, -1), 'LEFT'),
        ('ALIGN', (4, 0), (4, -1), 'RIGHT'),
        ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
        ('FONTSIZE', (0, 0), (-1, 0), 10),
        ('BOTTOMPADDING', (0, 0), (-1, 0), 8),
        ('TOPPADDING', (0, 0), (-1, 0), 8),
        ('BACKGROUND', (0, 1), (-1, -1), colors.HexColor("#f8fafc")),
        ('GRID', (0, 0), (-1, -1), 1, colors.HexColor("#e2e8f0")),
        ('FONTNAME', (0, 1), (-1, -1), 'Helvetica'),
        ('FONTSIZE', (0, 1), (-1, -1), 9),
    ]))

    elements.append(t)
    doc.build(elements)

    buf.seek(0)
    return buf.getvalue()


@router.get("/export/csv")
async def export_csv(
    current_user: CurrentUser = Depends(get_current_user),
    fy_start: Optional[int] = None,
    year: Optional[int] = None,
    month: Optional[int] = None,
    scope: Optional[str] = None,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
):
    q = build_export_query(current_user.firebase_uid, fy_start, year, month, scope, start_date, end_date)
    docs = await fetch_entry_docs(q, EntryRecord.entry_date.asc())
    return StreamingResponse(
        iter([_build_csv_bytes(docs)]),
        media_type="text/csv",
        headers={"Content-Disposition": "attachment; filename=finance_export.csv"},
    )


@router.get("/export/xlsx")
async def export_xlsx(
    current_user: CurrentUser = Depends(get_current_user),
    fy_start: Optional[int] = None,
    year: Optional[int] = None,
    month: Optional[int] = None,
    scope: Optional[str] = None,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
):
    q = build_export_query(current_user.firebase_uid, fy_start, year, month, scope, start_date, end_date)
    docs = await fetch_entry_docs(q, EntryRecord.entry_date.asc())
    payload = _build_xlsx_bytes(docs)
    return StreamingResponse(
        io.BytesIO(payload),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": "attachment; filename=finance_export.xlsx"},
    )


@router.get("/export/pdf")
async def export_pdf(
    current_user: CurrentUser = Depends(get_current_user),
    fy_start: Optional[int] = None,
    year: Optional[int] = None,
    month: Optional[int] = None,
    scope: Optional[str] = None,
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
):
    q = build_export_query(current_user.firebase_uid, fy_start, year, month, scope, start_date, end_date)
    docs = await fetch_entry_docs(q, EntryRecord.entry_date.asc())
    payload = _build_pdf_bytes(docs, scope)
    return StreamingResponse(
        io.BytesIO(payload),
        media_type="application/pdf",
        headers={"Content-Disposition": "attachment; filename=finance_export.pdf"},
    )


@router.get("/export/email/{format}")
async def export_email(
    format: Literal["xlsx", "pdf"],
    email: EmailStr = Query(...),
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    scope: Optional[str] = None,
    current_user: CurrentUser = Depends(get_current_user),
):
    """Generate a report for the given date range and email it as an attachment."""
    from app.core.email import send_email

    if not start_date or not end_date:
        raise HTTPException(status_code=400, detail="start_date and end_date are required for email delivery")

    q = build_range_query(current_user.firebase_uid, start_date, end_date, scope)
    docs = await fetch_entry_docs(q, EntryRecord.entry_date.asc())
    async with db.session() as session:
        user_record = await session.get(UserRecord, current_user.firebase_uid)
    user = row_to_dict(user_record) if user_record else None

    if format == "xlsx":
        payload = _build_xlsx_bytes(docs)
        media_type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        filename = "finance_export.xlsx"
    else:
        payload = _build_pdf_bytes(docs, scope)
        media_type = "application/pdf"
        filename = "finance_export.pdf"

    subject = f"Ledger Finance Export ({start_date} to {end_date})"
    body = (
        f"Hi {(user or {}).get('name') or 'there'},\n\n"
        f"Your finance report for {start_date} to {end_date} "
        f"({scope.title() if scope else 'all scopes'}) is attached.\n\n"
        "— Ledger"
    )

    ok = await send_email(subject, email, body, attachments=[(filename, payload, media_type)])
    if not ok:
        raise HTTPException(status_code=503, detail="Email could not be sent right now. Please try again later.")

    return {"ok": True, "message": f"Report emailed to {email}"}


# ════════════════════════════════════════════════════════════════════════════════
# Receipt OCR + parsing
# ════════════════════════════════════════════════════════════════════════════════

# ── Module-level constants ─────────────────────────────────────────────────────

# Receipt keywords used only to score OCR quality.
_SCORE_KW = [
    "total", "amount", "date", "invoice", "bill", "subtotal",
    "gst", "cgst", "sgst", "qty", "rs", "tax", "price",
    "receipt", "cash", "paid", "net", "due", "discount",
]

# OCR score below this triggers rotation scan + pytesseract fallback.
_LOW_CONFIDENCE = 500

# Lines that start with these tokens are boilerplate — not merchant names.
_SKIP_STARTS = (
    "bill", "ship", "invoice", "date", "qty", "quantity", "name",
    "time", "cashier", "item", "description", "amount", "subtotal",
    "total", "cash", "po#", "due", "#", "rate", "terms", "gstin",
    "routing", "account", "state", "bank", "payment", "gst", "cgst",
    "sgst", "igst", "tax", "sl", "sr", "no.", "mob", "phone", "tel",
    "email", "address", "city", "pin", "table", "order", "receipt",
    "thank", "visit", "print", "page", "regd", "reg.", "fssai",
    "store", "shop", "download", "app", "play", "google", "dl no",
    "license", "licence", "pan", "tin", "cin",
)

_SKIP_PATTERNS = [
    r"^\d+$",               # pure number
    r"^\d{1,2}[:/]\d{2}",  # time like 21:26
    r"^\W+$",               # only punctuation/symbols
    r"^(www\.|http)",       # URL
    r"^\d{4,}",             # starts with 4+ digits (codes, GSTINs)
    r"^[A-Z0-9]{5,}\d{4,}", # alphanumeric codes
]

_MONTH_MAP = {
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
    "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    "january": 1, "february": 2, "march": 3, "april": 4, "june": 6,
    "july": 7, "august": 8, "september": 9, "october": 10,
    "november": 11, "december": 12,
    "jan.": 1, "feb.": 2, "mar.": 3, "apr.": 4, "jun.": 6,
    "jul.": 7, "aug.": 8, "sep.": 9, "oct.": 10, "nov.": 11, "dec.": 12,
}

# (regex, format_name) — tried in order, first valid date wins.
_DATE_PATTERNS = [
    (r"\b(\d{1,2})[/\-\.](\d{1,2})[/\-\.](\d{4})\b", "dmy4"),
    (r"\b(\d{4})[/\-\.](\d{1,2})[/\-\.](\d{1,2})\b", "ymd4"),
    (r"\b(\d{1,2})[/\-\.](\d{1,2})[/\-\.](\d{2})\b",  "dmy2"),
    (r"\b(\d{1,2})[\s\-/\.]+([A-Za-z]{3,9})[\s\-/\.,]+(\d{4})\b", "dMonY"),
    (r"\b([A-Za-z]{3,9})[\s\-/\.]+(\d{1,2})[,\s]+(\d{4})\b", "Mdy"),
    # Compact run-on 8-digit dates: DDMMYYYY or YYYYMMDD
    (r"\b(\d{2})(\d{2})(\d{4})\b", "dmy4"),
    (r"\b(\d{4})(\d{2})(\d{2})\b", "ymd4"),
]

_YEAR_EXCLUDE = frozenset(float(y) for y in range(1990, 2101))

_WORD_TO_NUM = {
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
    "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
    "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18,
    "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40,
    "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
}

# ── Helpers ────────────────────────────────────────────────────────────────────

def _make_tmp_path(suffix: str) -> str:
    """Return a unique temp-file path WITHOUT opening it.

    NamedTemporaryFile on Windows holds an exclusive open handle that blocks
    PyMuPDF and PIL from writing to the same path.  A plain uuid-based path
    avoids this entirely.
    """
    return os.path.join(tempfile.gettempdir(), f"lp_{uuid.uuid4().hex}{suffix}")


def _clean_ocr_text(text: str) -> str:
    """Strip markdown fences and other LiteParse formatting artifacts before
    the text is passed to the field extractors."""
    # Remove fenced code blocks entirely (keep inner text)
    text = re.sub(r"```[^\n]*\n(.*?)```", r"\1", text, flags=re.DOTALL)
    # Remove stray ``` markers
    text = re.sub(r"```[^\n]*", "", text)
    # Remove markdown heading markers (keep the text)
    text = re.sub(r"^#{1,6}\s+", "", text, flags=re.MULTILINE)
    # Remove table separator lines (|---|---|)
    text = re.sub(r"^\s*\|?[\s\-|]+\|?\s*$", "", text, flags=re.MULTILINE)
    # Normalize currency symbols adjacent to digits → plain digit (₹1,200 → 1,200)
    text = re.sub(r"[₹$£€¥\u20B9]\s*", "", text)
    # Collapse multiple blank lines
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def _infer_category(note: str, raw_text: str = "", txn_type: str = "expense") -> str:
    """Canonical category label from merchant names / keywords, or 'Other'.
    Mapped onto the user's own category names later by categorize.resolve."""
    return categorize.infer_label(f"{note} {raw_text[:600]}", txn_type)


def _try_parse_date(groups, fmt: str):
    """Parse a regex match group tuple into (year, month, day) or None."""
    try:
        if fmt == "dmy4":
            d, mo, y = int(groups[0]), int(groups[1]), int(groups[2])
        elif fmt == "ymd4":
            y, mo, d = int(groups[0]), int(groups[1]), int(groups[2])
        elif fmt == "dmy2":
            d, mo, y = int(groups[0]), int(groups[1]), 2000 + int(groups[2])
        elif fmt == "dMonY":
            d = int(groups[0])
            mo = _MONTH_MAP.get(groups[1].lower().rstrip("."))
            y = int(groups[2])
            if mo is None:
                return None
        elif fmt == "Mdy":
            mo = _MONTH_MAP.get(groups[0].lower().rstrip("."))
            d = int(groups[1])
            y = int(groups[2])
            if mo is None:
                return None
        else:
            return None
        if y < 100:
            y += 2000
        if 2000 <= y <= 2100 and 1 <= mo <= 12 and 1 <= d <= 31:
            return (y, mo, d)
    except Exception:
        pass
    return None


def _date_from_line(line: str):
    """Try every date pattern on a single line; return (y, m, d) or None."""
    for pat, fmt in _DATE_PATTERNS:
        m = re.search(pat, line, re.IGNORECASE)
        if m:
            result = _try_parse_date(m.groups(), fmt)
            if result:
                return result
    return None


# ── Main parser ────────────────────────────────────────────────────────────────

def extract_receipt_data_from_text(text: str) -> dict:
    """Extract note, date, amount, type, scope, category from raw OCR text."""
    text = _clean_ocr_text(text)
    lines = [l.strip() for l in text.split("\n") if l.strip()]
    text_lower = text.lower()

    # ── 1. Merchant / Note ────────────────────────────────────────────────────
    note = ""
    for line in lines:
        cleaned = re.sub(r"[^a-zA-Z0-9\s&/\-]", "", line).strip()
        cl = cleaned.lower()
        alpha_chars = sum(1 for c in cleaned if c.isalpha())
        # Require at least one word with 4+ consecutive letters (filters garbled OCR)
        has_real_word = bool(re.search(r"[a-zA-Z]{4,}", cleaned))
        if (
            cleaned
            and len(cleaned) > 3
            and alpha_chars >= 3
            and has_real_word
            and not cl.startswith(_SKIP_STARTS)
            and not any(re.search(p, cleaned) for p in _SKIP_PATTERNS)
        ):
            note = cleaned[:80]
            break
    if not note:
        note = "Imported Receipt"

    # ── 2. Date ───────────────────────────────────────────────────────────────
    # Priority 1 → invoice/bill date lines (not "due date")
    inv_lines = [l for l in lines
                 if re.search(r"invoice\s*date|bill\s*date|dt[\.:)]", l, re.IGNORECASE)
                 and not re.search(r"\bdue\b", l, re.IGNORECASE)]
    # Priority 2 → any generic "date" line (not "due date")
    gen_lines = [l for l in lines
                 if re.search(r"\bdate\b|dt[\.:)]", l, re.IGNORECASE)
                 and l not in inv_lines
                 and not re.search(r"due\s*date", l, re.IGNORECASE)]
    # Priority 3 → everything else
    rest_lines = [l for l in lines if l not in inv_lines and l not in gen_lines]

    date_str = None
    for line in inv_lines + gen_lines + rest_lines:
        result = _date_from_line(line)
        if result:
            y, mo, d = result
            date_str = f"{y:04d}-{mo:02d}-{d:02d}"
            break
    if not date_str:
        date_str = datetime.now().strftime("%Y-%m-%d")

    # ── 3. Amount ─────────────────────────────────────────────────────────────
    # Cascade: word amounts → explicit total label → subtotal+tax →
    # total-line decimal → any decimal → integer fallback.
    # Lines that contain "%" are always skipped to avoid grabbing GST rates.

    amount = 0.0

    # Step 0 — written-word thousands ("five thousand", "15 thousand 500")
    _wm = re.search(
        r"\b(" + "|".join(_WORD_TO_NUM) + r"|\d+)\s+thousand(?:\s+(?:and\s+)?(\d+))?",
        text_lower,
    )
    if _wm:
        try:
            base = _WORD_TO_NUM.get(_wm.group(1)) or float(_wm.group(1))
            remainder = float(_wm.group(2)) if _wm.group(2) else 0
            amount = base * 1000 + remainder
        except Exception:
            pass

    if amount == 0.0:
        _th = re.search(r"\b(\d[\d,]*)\s*thousand\b", text_lower)
        if _th:
            try:
                amount = float(_th.group(1).replace(",", "")) * 1000
            except Exception:
                pass

    if amount == 0.0:
        # Step 1 — explicit grand/invoice/payable total label
        # Searches a 5-line window (covers large invoices where amount is on next line).
        _TOTAL_LABELS = re.compile(
            r"invoice\s*total|grand\s*total|g\.?\s*total|net\s*total|net\s*amount|"
            r"total\s*amount|payable\s*amount|amount\s*payable|balance\s*due|"
            r"bill\s*total|total\s*due|total\s*payable",
            re.IGNORECASE,
        )
        for i, line in enumerate(lines):
            if _TOTAL_LABELS.search(line):
                block = " ".join(lines[i:i + 5])
                candidates = []
                for n in re.findall(r"[\d,]+\.\d{2}", block):
                    try:
                        v = float(n.replace(",", ""))
                        if 1.0 <= v <= 500000.0 and v not in _YEAR_EXCLUDE:
                            candidates.append(v)
                    except ValueError:
                        pass
                if candidates:
                    amount = max(candidates)
                    break

    if amount == 0.0:
        # Step 2 — subtotal + GST + round-off
        # Only used when no explicit total label was found.
        subtotal = tax_amount = round_off = 0.0
        for i, line in enumerate(lines):
            if re.search(r"\bsub\s*-?\s*total\b", line, re.IGNORECASE) and subtotal == 0.0:
                block = " ".join(lines[i:i + 8])
                m = re.search(r"([\d,]+\.\d{2})", block)
                if m:
                    try:
                        subtotal = float(m.group(1).replace(",", ""))
                    except ValueError:
                        pass
        for i, line in enumerate(lines):
            if re.search(r"\b(gst|cgst|sgst|igst|vat|tax)\b", line, re.IGNORECASE) \
               and not re.search(r"\bsub\b", line, re.IGNORECASE):
                block = " ".join(lines[i:i + 8])
                for n in re.findall(r"([\d,]+\.\d{2})", block):
                    try:
                        v = float(n.replace(",", ""))
                        if v not in {2.5, 5.0, 9.0, 12.0, 18.0, 28.0} and v != subtotal:
                            tax_amount += v
                            break
                    except ValueError:
                        pass
        for i, line in enumerate(lines):
            if re.search(r"\bround\b", line, re.IGNORECASE):
                block = " ".join(lines[i:i + 4])
                m = re.search(r"([+-]?[\d,]+\.\d{2}|[+-]?\d+)", block)
                if m:
                    try:
                        v = float(m.group(1))
                        if abs(v) < 10:
                            round_off = v
                    except ValueError:
                        pass
        if subtotal > 0:
            amount = round(subtotal + tax_amount + round_off, 2)

    if amount == 0.0:
        # Step 3 — largest decimal on total/cash/paid/net/payable/g.total lines
        _TOTAL_LINE = re.compile(
            r"\btotal\b|\bcash\b|\bpaid\b|\bnet\b|\bpayable\b|g\.?\s*total",
            re.IGNORECASE,
        )
        for line in lines:
            if "%" in line:
                continue
            if _TOTAL_LINE.search(line):
                for n in re.findall(r"[\d,]+\.\d{2}", line):
                    try:
                        v = float(n.replace(",", ""))
                        if 1.0 <= v <= 500000.0 and v not in _YEAR_EXCLUDE and v > amount:
                            amount = v
                    except ValueError:
                        pass

    if amount == 0.0:
        # Step 4 — fallback: use the last decimal found in the receipt.
        # Often the last number is the final total (after discounts, which make the subtotal larger).
        # We skip percentage lines and lines that look like phone/licence numbers.
        _PHONE_LINE = re.compile(
            r"\b(mob|phone|tel|gstin|dl\.?\s*no|licence|lic\.?\s*no|account|acct|routing)\b",
            re.IGNORECASE,
        )
        candidates = []
        for line in lines:
            if "%" in line:
                continue
            if _PHONE_LINE.search(line):
                continue
            for n in re.findall(r"[\d,]+\.\d{2}", line):
                try:
                    v = float(n.replace(",", ""))
                    if 1.0 <= v <= 500000.0 and v not in _YEAR_EXCLUDE:
                        candidates.append(v)
                except ValueError:
                    pass
        if candidates:
            # We pick the last candidate as it's most likely the final total at the bottom
            amount = candidates[-1]

    if amount == 0.0:
        # Step 5 — integer amounts with no decimal (e.g. "1200", "15000")
        # Skip lines with phone/licence/GSTIN keywords to avoid false positives.
        _PHONE_LINE = re.compile(
            r"\b(mob|phone|tel|gstin|dl\.?\s*no|licence|lic\.?\s*no|account|acct|routing|pin)\b",
            re.IGNORECASE,
        )
        for line in lines:
            if "%" in line:
                continue
            if _PHONE_LINE.search(line):
                continue
            for n in re.findall(r"\b(\d{3,6})\b", line):
                try:
                    v = float(n)
                    if 1.0 <= v <= 500000.0 and v not in _YEAR_EXCLUDE and v > amount:
                        amount = v
                except ValueError:
                    pass

    category = _infer_category(note, text)

    return {
        "note": note,
        "date": date_str,
        "amount": amount,
        "type": "expense",
        "scope": "personal",
        "category": category,
    }


# ── OCR pipeline ───────────────────────────────────────────────────────────────

def _load_candidate_images(tmp_path: str, suffix: str, tmp_clean_files: list) -> list:
    """Load images from a PDF (all pages: embedded + rasterised at 300 DPI) or
    a single image file. EXIF rotation is applied so downstream stages always
    see upright images.

    Uses _make_tmp_path() (a plain path string, never an open handle) to avoid
    the Windows NamedTemporaryFile exclusive-lock problem.
    """
    from PIL import Image, ImageOps

    candidate_imgs = []
    ext = suffix.lower()

    if ext == ".pdf":
        try:
            import fitz
            doc = fitz.open(tmp_path)
            for page_idx in range(len(doc)):
                page = doc[page_idx]
                # Embedded images (e.g. JPEG stored inside the PDF)
                for img_ref in page.get_images(full=True):
                    try:
                        base_image = doc.extract_image(img_ref[0])
                        path = _make_tmp_path(".jpg")
                        with open(path, "wb") as f:
                            f.write(base_image["image"])
                        tmp_clean_files.append(path)
                        img = Image.open(path)
                        try:
                            img = ImageOps.exif_transpose(img)
                        except Exception:
                            pass
                        candidate_imgs.append(img)
                    except Exception:
                        pass
                # Full-page raster at 300 DPI (catches text/vector PDFs too)
                pix = page.get_pixmap(dpi=300)
                path = _make_tmp_path(".png")
                pix.save(path)          # file not open → no Windows lock
                tmp_clean_files.append(path)
                candidate_imgs.append(Image.open(path))
            doc.close()
        except Exception:
            pass

    elif ext in [".png", ".jpg", ".jpeg", ".bmp", ".webp"]:
        try:
            img = Image.open(tmp_path)
            try:
                img = ImageOps.exif_transpose(img)
            except Exception:
                pass
            candidate_imgs.append(img)
        except Exception:
            pass

    return candidate_imgs


def _auto_deskew(pil_img) -> "Image.Image":
    """Auto-deskew a tilted scan using OpenCV minAreaRect."""
    try:
        import cv2
        import numpy as np
        arr = np.array(pil_img.convert("L"), dtype=np.uint8)
        _, thresh = cv2.threshold(arr, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
        coords = cv2.findNonZero(thresh)
        if coords is None:
            return pil_img
        angle = cv2.minAreaRect(coords)[-1]
        angle = -(90 + angle) if angle < -45 else -angle
        if abs(angle) < 0.5:
            return pil_img
        h, w = arr.shape[:2]
        M = cv2.getRotationMatrix2D((w // 2, h // 2), angle, 1.0)
        rotated = cv2.warpAffine(arr, M, (w, h), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
        return Image.fromarray(rotated)
    except Exception:
        return pil_img


def _preprocess_image(pil_img) -> list:
    """Return up to 4 preprocessed variants of an image for OCR:
    grayscale, contrast-boosted, CLAHE+Otsu binary, colour-channel isolation."""
    from PIL import Image, ImageEnhance
    import numpy as np

    results = []
    try:
        gray = pil_img.convert("L")
        w, h = gray.size
        # Upscale small images to at least 1200px on the long edge
        if max(w, h) < 1200:
            scale = 1200 / max(w, h)
            gray = gray.resize((int(w * scale), int(h * scale)), Image.Resampling.LANCZOS)
        gray = _auto_deskew(gray)

        # Variant 1: plain grayscale
        results.append(gray)

        # Variant 2: contrast-boosted (helps faded thermal receipts)
        try:
            results.append(ImageEnhance.Contrast(gray).enhance(2.0))
        except Exception:
            pass

        # Variant 3: CLAHE + Otsu binarization (best for low-contrast scans)
        try:
            import cv2
            arr = np.array(gray, dtype=np.uint8)
            clahe = cv2.createCLAHE(clipLimit=3.0, tileGridSize=(8, 8))
            arr_c = clahe.apply(arr)
            _, arr_b = cv2.threshold(arr_c, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
            arr_d = cv2.fastNlMeansDenoising(arr_b, h=10)
            results.append(Image.fromarray(arr_d))
        except ImportError:
            pass
        except Exception:
            pass

        # Variant 4: colour channel isolation (strips blue stamp ink)
        try:
            if pil_img.mode in ("RGB", "RGBA"):
                arr_c = np.array(pil_img.convert("RGB")).astype(np.float32)
                r_c, g_c, b_c = arr_c[:, :, 0], arr_c[:, :, 1], arr_c[:, :, 2]
                iso = np.clip(255 - (b_c - r_c) * 2, 0, 255).astype(np.uint8)
                results.append(Image.fromarray(iso))
        except Exception:
            pass

    except Exception:
        pass

    return results or [pil_img.convert("L")]


def _score_ocr_text(text: str) -> int:
    """Score OCR output quality: longer text with more receipt keywords scores higher."""
    l_txt = text.lower()
    kw_hits = sum(1 for k in _SCORE_KW if k in l_txt)
    return len(text.strip()) + kw_hits * 300


def _ocr_with_liteparse(path: str, parser) -> str:
    """Run LiteParse on an image path and return the extracted text."""
    try:
        res = parser.parse(path)
        return getattr(res, "markdown", "") or getattr(res, "text", "") or str(res)
    except Exception:
        return ""


def _ocr_with_tesseract(pil_img) -> str:
    """Run pytesseract as a fallback OCR engine (optional dependency)."""
    try:
        import pytesseract
        return pytesseract.image_to_string(pil_img)
    except Exception:
        return ""


def _merge_ocr_texts(*texts: str) -> str:
    """Merge OCR output from multiple engines, de-duplicating identical lines."""
    seen: set = set()
    merged = []
    for t in texts:
        if not t:
            continue
        for line in t.split("\n"):
            s = line.strip()
            if s and s.lower() not in seen:
                seen.add(s.lower())
                merged.append(s)
    return "\n".join(merged)


def _ocr_receipt(tmp_path: str, suffix: str, tmp_clean_files: list) -> str:
    """Full OCR pipeline (LiteParse-only, no API keys):

    Stage 1 — Preprocess (deskew, upscale, CLAHE, Otsu) then OCR with LiteParse.
    Stage 2 — If score < threshold, try 90/180/270° rotations.
    Stage 3 — If still low, merge with pytesseract output (if installed).

    All temp files are created via _make_tmp_path() to avoid Windows file-lock
    errors that occur with NamedTemporaryFile.
    """
    from liteparse import LiteParse

    candidate_imgs = _load_candidate_images(tmp_path, suffix, tmp_clean_files)
    if not candidate_imgs:
        return ""

    parser = LiteParse(output_format="markdown")
    best_text = ""
    best_score = -1

    def _save_and_ocr(img) -> tuple[str, int]:
        """Save PIL image to a fresh temp path, OCR it, return (text, score)."""
        path = _make_tmp_path(".jpg")
        img.save(path)                  # No open handle → PIL writes cleanly
        tmp_clean_files.append(path)
        text = _ocr_with_liteparse(path, parser)
        return text, _score_ocr_text(text)

    # Stage 1: preprocessed variants at original orientation
    for img in candidate_imgs:
        for variant in _preprocess_image(img):
            text, score = _save_and_ocr(variant)
            if score > best_score:
                best_score, best_text = score, text

    # Stage 2: rotation scan when confidence is low
    if best_score < _LOW_CONFIDENCE:
        for img in candidate_imgs:
            for rot in (90, 180, 270):
                rotated = img.rotate(rot, expand=True)
                for variant in _preprocess_image(rotated):
                    text, score = _save_and_ocr(variant)
                    if score > best_score:
                        best_score, best_text = score, text

    # Stage 3: pytesseract merge when LiteParse is still weak
    if best_score < _LOW_CONFIDENCE:
        for img in candidate_imgs:
            t = _ocr_with_tesseract(img)
            if t and t.strip():
                merged = _merge_ocr_texts(best_text, t)
                score = _score_ocr_text(merged)
                if score > best_score:
                    best_score, best_text = score, merged

    return best_text


# ── Statement Parsing ──────────────────────────────────────────────────────────

# ── Import endpoint ────────────────────────────────────────────────────────────

_MEDIA_TYPES = {".pdf": "application/pdf", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp"}


def _run_import(content: bytes, suffix: str, uid: str, user_cats: dict[str, list[str]]) -> list[dict]:
    """Blocking import pipeline; called through asyncio.to_thread."""
    tmp_clean_files: list[str] = []
    try:
        tmp_path = _make_tmp_path(suffix)
        with open(tmp_path, "wb") as f:
            f.write(content)
        tmp_clean_files.append(tmp_path)

        if suffix in (".csv", ".xlsx"):
            try:
                rows = importer.parse_tabular(tmp_path, suffix, _infer_category)
            except ValueError as exc:
                raise HTTPException(status_code=422, detail=str(exc))
        else:
            rows = importer.ai_extract(content, _MEDIA_TYPES[suffix], user_cats)
            if not rows:
                text = importer.pdf_text_layer(tmp_path) if suffix == ".pdf" else ""
                if len(text.strip()) < 50:
                    def _ocr_image(img):
                        path = _make_tmp_path(".png")
                        img.save(path)
                        tmp_clean_files.append(path)
                        return _ocr_receipt(path, ".png", tmp_clean_files)
                    text = importer.ocr_every_page(tmp_path, suffix, _ocr_image)
                if not text.strip():
                    raise HTTPException(status_code=422, detail="Could not read any text from the file. Try a clearer photo or the bank's PDF/CSV.")
                if importer.looks_like_statement(text):
                    rows = importer.parse_statement_text(text, _infer_category)
                    if not rows:
                        raise HTTPException(status_code=422, detail="This looks like a statement but no transactions could be read.")
                else:
                    parsed = extract_receipt_data_from_text(text)
                    rows = [{
                        "id": str(uuid.uuid4()),
                        "date": parsed["date"],
                        "amount": parsed["amount"],
                        "type": parsed.get("type", "expense"),
                        "scope": parsed.get("scope", "personal"),
                        "category": parsed.get("category", "Other"),
                        "note": parsed.get("note", ""),
                    }]
        for item in rows:
            item["user_id"] = uid
            item["category"] = categorize.resolve(item.get("category"), item.get("note", ""), item.get("type", "expense"), user_cats)
        return rows
    finally:
        for p in tmp_clean_files:
            try:
                os.remove(p)
            except OSError:
                pass


@router.post("/entries/import/preview")
async def import_receipt_preview(
    file: UploadFile = File(...),
    current_user: CurrentUser = Depends(get_current_user),
    _ = Depends(require_premium)
):
    """Upload a bill/receipt photo, a PDF (bill or multi-page statement) or a CSV/XLSX statement.
    Returns draft entries for the user to review. Does NOT save to the database."""
    suffix = os.path.splitext(file.filename or "")[1].lower() or ".jpg"
    if suffix == ".xls":
        raise HTTPException(status_code=415, detail="Old .xls files are not supported. Save it as .xlsx or .csv, or upload the PDF statement.")
    if suffix not in {".jpg", ".jpeg", ".png", ".webp", ".pdf", ".csv", ".xlsx"}:
        raise HTTPException(status_code=415, detail="Unsupported file type")
    content = await file.read(IMPORT_MAX_BYTES + 1)
    if not content:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(content) > IMPORT_MAX_BYTES:
        raise HTTPException(status_code=413, detail="File too large. Max 10MB")
    async with db.session() as session:
        cat_rows = (await session.execute(
            select(CategoryRecord.name, CategoryRecord.category_type)
            .where(CategoryRecord.user_id == current_user.firebase_uid)
        )).all()
    user_cats: dict[str, list[str]] = {"expense": [], "income": []}
    for name, ctype in cat_rows:
        user_cats.setdefault(ctype, []).append(name)
    try:
        return await asyncio.to_thread(_run_import, content, suffix, current_user.firebase_uid, user_cats)
    except HTTPException:
        raise
    except Exception:
        logger.exception("Import failed")
        raise HTTPException(status_code=422, detail="Could not process this file. Please try another format.")


@router.post("/entries/import/confirm")
async def import_confirm(
    req: BulkConfirmRequest,
    current_user: CurrentUser = Depends(get_current_user),
    _ = Depends(require_premium)
):
    """Bulk insert reviewed entries. Rows already in the ledger (same date, amount,
    type and note) are skipped so re-importing a statement does not duplicate it."""
    if not req.entries:
        return {"inserted_count": 0, "skipped_duplicates": 0}
    if len(req.entries) > 2000:
        raise HTTPException(status_code=413, detail="Import at most 2000 entries at a time")
    uid = current_user.firebase_uid
    wanted = [e for e in req.entries if e.user_id == uid]
    if not wanted:
        raise HTTPException(status_code=400, detail="No valid entries to insert")

    dates = [date.fromisoformat(e.date) for e in wanted]
    async with db.session() as session:
        existing = (
            await session.execute(
                select(EntryRecord.entry_date, EntryRecord.amount, EntryRecord.entry_type, EntryRecord.note).where(
                    EntryRecord.user_id == uid,
                    EntryRecord.entry_date >= min(dates),
                    EntryRecord.entry_date <= max(dates),
                )
            )
        ).all()
        seen = {(d, Decimal(str(a)).quantize(Decimal("0.01")), t, (n or "").strip().lower()) for d, a, t, n in existing}
        records, skipped = [], 0
        for entry, entry_date in zip(wanted, dates):
            amount = parse_rupees(entry.amount)
            key = (entry_date, amount, entry.type, (entry.note or "").strip().lower())
            if key in seen:
                skipped += 1
                continue
            seen.add(key)
            records.append(
                EntryRecord(
                    id=str(uuid.uuid4()),  # never trust client ids
                    user_id=uid,
                    entry_date=entry_date,
                    amount=amount,
                    entry_type=entry.type,
                    scope=entry.scope,
                    category=entry.category,
                    note=entry.note or "",
                )
            )
        session.add_all(records)
        await session.commit()
    return {"inserted_count": len(records), "skipped_duplicates": skipped}
