"""Statement and bill import: AI extraction first, rule-based parsing as fallback.

Pipeline for one upload:
  CSV / XLSX      -> tabular parser (header-row detection, Dr/Cr, balance columns)
  PDF / image     -> Gemini document extraction (all pages, any layout) when a key
                     is configured; otherwise or on failure:
                     embedded PDF text, else per-page OCR of EVERY page, then
                     statement-line parser (balance-delta sign) or receipt parser.

Everything here is synchronous and CPU/IO heavy: callers run it in a thread.
"""
from __future__ import annotations

import csv
import io
import logging
import os
import re
import uuid
from datetime import date
from decimal import Decimal, InvalidOperation
from typing import List, Literal, Optional

from pydantic import BaseModel, Field

logger = logging.getLogger(__name__)

MAX_ROWS = 2000
MAX_OCR_PAGES = 25

_MONTHS = {
    m: i
    for i, names in enumerate(
        [
            ("jan", "january"), ("feb", "february"), ("mar", "march"), ("apr", "april"),
            ("may",), ("jun", "june"), ("jul", "july"), ("aug", "august"),
            ("sep", "sept", "september"), ("oct", "october"), ("nov", "november"), ("dec", "december"),
        ],
        start=1,
    )
    for m in names
}

# Date at the start of a statement line (optionally followed by a value date).
_LINE_DATE = re.compile(
    r"^\s*(?:"
    r"(?P<d1>\d{1,2})[/\-.](?P<m1>\d{1,2})[/\-.](?P<y1>\d{2,4})"
    r"|(?P<y2>\d{4})[/\-.](?P<m2>\d{1,2})[/\-.](?P<d2>\d{1,2})"
    r"|(?P<d3>\d{1,2})[\s\-/.]*(?P<mon3>[A-Za-z]{3,9})[\s\-/.,]*(?P<y3>\d{2,4})"
    r")\b"
)
# Money: 1,23,456.78 | 1234.5 | (500.00) | -500.00 | 500.00 Dr/Cr
_MONEY = re.compile(
    r"(?<![\w/.\-])\(?-?(?:₹|rs\.?|inr)?\s?(?:\d{1,3}(?:,\d{2,3})+|\d+)\.\d{1,2}\)?(?:\s?(?:cr|dr)\b)?",
    re.IGNORECASE,
)
_SKIP_LINE = re.compile(
    r"opening balance|closing balance|balance (?:b/?f|c/?f|forward|brought)|brought forward|carried forward|"
    r"^total\b|grand total|statement summary|page \d+ of",
    re.IGNORECASE,
)
_INCOME_HINT = re.compile(
    r"\b(salary|sal cr|credit(?:ed)?|deposit|interest|int\.?pd|refund|reversal|cashback|dividend|"
    r"neft cr|imps cr|upi cr|by transfer|by clg|received)\b",
    re.IGNORECASE,
)


# ── small helpers ──────────────────────────────────────────────────────────────

def parse_money(raw) -> Optional[Decimal]:
    """Parse an Indian/International money string. Sign: negative for (x), -x or 'Dr'."""
    if raw is None:
        return None
    if isinstance(raw, (int, float, Decimal)):
        try:
            return Decimal(str(raw))
        except InvalidOperation:
            return None
    s = str(raw).strip().lower()
    if not s or s in {"-", "nan", "none"}:
        return None
    neg = s.startswith("(") and s.endswith(")") or s.startswith("-") or s.endswith("dr")
    s = re.sub(r"[^\d.]", "", s)
    if not s or s.count(".") > 1:
        return None
    try:
        val = Decimal(s)
    except InvalidOperation:
        return None
    return -val if neg else val


def parse_date_any(raw) -> Optional[date]:
    if raw is None or raw == "":
        return None
    if hasattr(raw, "year") and hasattr(raw, "month"):
        return date(raw.year, raw.month, raw.day)
    m = _LINE_DATE.match(str(raw).strip())
    if not m:
        return None
    try:
        if m.group("d1"):
            d, mo, y = int(m.group("d1")), int(m.group("m1")), int(m.group("y1"))
        elif m.group("y2"):
            y, mo, d = int(m.group("y2")), int(m.group("m2")), int(m.group("d2"))
        else:
            d, y = int(m.group("d3")), int(m.group("y3"))
            mo = _MONTHS.get(m.group("mon3").lower())
            if not mo:
                return None
        if y < 100:
            y += 2000
        result = date(y, mo, d)
        return result if 2000 <= result.year <= 2100 else None
    except ValueError:
        return None


def _row(dt: date, amount: Decimal, txn_type: str, note: str, category: str) -> dict:
    return {
        "id": str(uuid.uuid4()),
        "date": dt.isoformat(),
        "amount": float(abs(amount).quantize(Decimal("0.01"))),
        "type": txn_type,
        "scope": "personal",
        "category": category[:60] or "Other",
        "note": re.sub(r"\s+", " ", note).strip()[:200] or "Bank transaction",
    }


# ── CSV / XLSX ─────────────────────────────────────────────────────────────────

_COLS = {
    "date": ("txn date", "transaction date", "tran date", "posting date", "date", "value date"),
    "desc": ("narration", "description", "particulars", "remarks", "details", "transaction details"),
    "debit": ("withdrawal", "debit", "dr amount", "paid out", "withdrawal amt"),
    "credit": ("deposit", "credit", "cr amount", "paid in", "deposit amt"),
    "amount": ("amount", "txn amount", "transaction amount"),
    "drcr": ("dr/cr", "cr/dr", "type", "debit/credit", "txn type"),
    "balance": ("balance", "closing balance", "running balance"),
}


def _read_table(path: str, ext: str) -> list[list]:
    if ext == ".csv":
        with open(path, "rb") as f:
            raw = f.read()
        text = raw.decode("utf-8-sig", errors="replace")
        try:
            dialect = csv.Sniffer().sniff(text[:4096], delimiters=",;\t|")
        except csv.Error:
            dialect = csv.excel
        return [row for row in csv.reader(io.StringIO(text), dialect)]
    from openpyxl import load_workbook

    wb = load_workbook(path, read_only=True, data_only=True)
    rows: list[list] = []
    for ws in wb.worksheets:  # multi-sheet exports: read them all
        rows.extend([list(r) for r in ws.iter_rows(values_only=True)])
    wb.close()
    return rows


def _match_headers(cells: list) -> dict:
    found: dict = {}
    norm = [re.sub(r"[^a-z/ ]", "", str(c or "").lower()).strip() for c in cells]
    for key, names in _COLS.items():
        for name in names:  # priority order inside each group
            for idx, cell in enumerate(norm):
                if idx in found.values() or not cell:
                    continue
                if cell == name or (len(name) > 4 and name in cell):
                    found[key] = idx
                    break
            if key in found:
                break
    return found


def parse_tabular(path: str, ext: str, infer_category) -> list[dict]:
    rows = _read_table(path, ext)
    header_idx, cols = None, {}
    for i, r in enumerate(rows[:60]):  # banks put 10-25 lines of account info first
        c = _match_headers(r)
        if "date" in c and ("debit" in c or "credit" in c or "amount" in c):
            header_idx, cols = i, c
            break
    if header_idx is None:
        raise ValueError("Could not find the Date and Amount columns. Export the statement as CSV or XLSX with column headers.")

    out: list[dict] = []
    prev_balance: Optional[Decimal] = None
    for r in rows[header_idx + 1:]:
        if len(out) >= MAX_ROWS:
            break
        get = lambda k: r[cols[k]] if k in cols and cols[k] < len(r) else None  # noqa: E731
        dt = parse_date_any(get("date"))
        note = " ".join(str(x) for x in [get("desc")] if x not in (None, "")).strip()
        if not dt:
            # Continuation line of a wrapped narration
            if out and note and not any(get(k) for k in ("debit", "credit", "amount")):
                out[-1]["note"] = (out[-1]["note"] + " " + note)[:200]
            continue
        if _SKIP_LINE.search(note):
            continue
        balance = parse_money(get("balance"))
        txn_type, amount = None, None
        debit, credit = parse_money(get("debit")), parse_money(get("credit"))
        if debit:
            amount, txn_type = abs(debit), "expense"
        elif credit:
            amount, txn_type = abs(credit), "income"
        else:
            amt = parse_money(get("amount"))
            if amt:
                amount = abs(amt)
                flag = str(get("drcr") or "").lower()
                if "cr" in flag or "credit" in flag or "dep" in flag:
                    txn_type = "income"
                elif "dr" in flag or "debit" in flag or "wd" in flag:
                    txn_type = "expense"
                elif balance is not None and prev_balance is not None:
                    txn_type = "income" if balance > prev_balance else "expense"
                elif amt < 0:
                    txn_type = "expense"
                else:
                    txn_type = "income" if _INCOME_HINT.search(note) else "expense"
        if balance is not None:
            prev_balance = balance
        if not amount:
            continue
        out.append(_row(dt, amount, txn_type, note, infer_category(note, "")))
    if not out:
        raise ValueError("No transactions found in the file.")
    return out


# ── statement text (PDF text layer or OCR) ─────────────────────────────────────

def looks_like_statement(text: str) -> bool:
    hits = 0
    for line in text.splitlines():
        if _LINE_DATE.match(line) and _MONEY.search(line):
            hits += 1
            if hits >= 3:
                return True
    return False


def parse_statement_text(text: str, infer_category) -> list[dict]:
    """Parse statement lines of the form: DATE [VALUE DATE] NARRATION ... AMOUNT [AMOUNT] BALANCE.

    Direction comes from the running balance whenever two balances are known,
    which is how every Indian bank statement is laid out; Dr/Cr markers and
    keywords are only fallbacks.
    """
    out: list[dict] = []
    prev_balance: Optional[Decimal] = None
    pending: Optional[dict] = None

    def flush():
        nonlocal pending
        if pending:
            out.append(pending)
            pending = None

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        m = _LINE_DATE.match(line)
        dt = parse_date_any(line) if m else None
        monies = [mm for mm in _MONEY.finditer(line)]
        if _SKIP_LINE.search(line):
            # still learn the opening balance
            if monies and re.search(r"opening|brought|b/?f", line, re.I):
                prev_balance = parse_money(monies[-1].group())
            flush()
            continue
        if not dt or not monies:
            # Wrapped narration belongs to the previous transaction
            if pending and not monies and len(line) < 120:
                pending["note"] = (pending["note"] + " " + line)[:200]
            continue
        flush()
        rest = line[m.end():]
        rest = _LINE_DATE.sub("", rest.strip(), count=1)  # drop value date
        values = [parse_money(mm.group()) for mm in monies]
        values = [v for v in values if v is not None]
        if not values:
            continue
        narration = rest
        for mm in monies:
            narration = narration.replace(mm.group(), " ")
        narration = re.sub(r"\s+", " ", narration).strip(" -|")

        balance = abs(values[-1]) if len(values) >= 2 else None
        amount = abs(values[0])
        txn_type = None
        if balance is not None and prev_balance is not None and balance != prev_balance:
            delta = balance - prev_balance
            txn_type = "income" if delta > 0 else "expense"
            # The amount must match the balance move; trust the delta when OCR blurred the amount
            if abs(abs(delta) - amount) > Decimal("0.05") and len(values) >= 2:
                cand = [abs(v) for v in values[:-1] if abs(abs(v) - abs(delta)) <= Decimal("0.05")]
                amount = cand[0] if cand else abs(delta)
        if txn_type is None:
            tail = line.lower()
            if re.search(r"\bcr\b", tail):
                txn_type = "income"
            elif re.search(r"\bdr\b", tail):
                txn_type = "expense"
            elif len(values) >= 3:
                # Columns: withdrawal, deposit, balance -> whichever slot is filled
                txn_type = "expense"
            else:
                txn_type = "income" if _INCOME_HINT.search(narration) else "expense"
        if balance is not None:
            prev_balance = balance
        if amount <= 0:
            continue
        pending = _row(dt, amount, txn_type, narration, infer_category(narration, ""))
        if len(out) >= MAX_ROWS:
            break
    flush()
    for item in out:
        item["category"] = infer_category(item["note"], "")
    return out


# ── multi-page OCR ─────────────────────────────────────────────────────────────

def pdf_text_layer(path: str) -> str:
    """Embedded text of every page, words regrouped into visual lines."""
    import fitz

    pages = []
    with fitz.open(path) as doc:
        for page in doc:
            rows: dict = {}
            for w in page.get_text("words"):
                rows.setdefault(round(w[1] / 4), []).append(w)
            lines = [" ".join(x[4] for x in sorted(ws, key=lambda w: w[0])) for _, ws in sorted(rows.items())]
            pages.append("\n".join(lines))
    return "\n".join(pages).strip()


def ocr_every_page(path: str, ext: str, ocr_one_image) -> str:
    """OCR each page separately and join them, so page 2..N are not dropped."""
    from PIL import Image, ImageOps

    images = []
    if ext == ".pdf":
        import fitz

        with fitz.open(path) as doc:
            for i, page in enumerate(doc):
                if i >= MAX_OCR_PAGES:
                    break
                pix = page.get_pixmap(dpi=300)
                images.append(Image.open(io.BytesIO(pix.tobytes("png"))))
    else:
        img = Image.open(path)
        try:
            img = ImageOps.exif_transpose(img)
        except Exception:
            pass
        images.append(img)
    return "\n".join(t for t in (ocr_one_image(img) for img in images) if t and t.strip())


# ── AI extraction (Gemini, all pages, any layout) ──────────────────────────────

class AITxn(BaseModel):
    date: str = Field(description="Transaction or bill date, YYYY-MM-DD")
    amount: float = Field(gt=0, description="Positive amount in rupees")
    type: Literal["income", "expense"]
    category: str = Field(description="Short category, e.g. Food & Dining, Groceries, Shopping, Travel, Fuel, Bills & Utilities, Rent, Salary, Transfer, Other")
    note: str = Field(description="Merchant / narration, max 100 chars")


class AIExtraction(BaseModel):
    document_kind: Literal["bank_statement", "card_statement", "bill", "other"]
    transactions: List[AITxn]


_AI_PROMPT = (
    "Extract financial transactions from this document for an Indian personal finance app.\n"
    "- Bank or card statement: return EVERY transaction row on EVERY page. Skip opening/closing balance, "
    "totals and summary rows. A withdrawal/debit is 'expense', a deposit/credit is 'income'. "
    "Use the running balance to decide direction when columns are unclear.\n"
    "- Bill or receipt (restaurant, hotel, mall, fuel, utility, pharmacy, etc.): return ONE expense for the "
    "final payable amount (grand total / net payable, including taxes, after discounts; never a subtotal "
    "or the cash tendered/change). Note = merchant name.\n"
    "- Dates are usually day-first (DD/MM/YYYY). Amounts are rupees; drop currency symbols and commas.\n"
    "- Never invent rows. If nothing financial is present return document_kind 'other' with no transactions."
)


def ai_extract(content: bytes, media_type: str, user_categories: Optional[dict] = None) -> Optional[list[dict]]:
    """Gemini reads PDFs (all pages) and photos directly. Returns None when unavailable or failed."""
    if os.environ.get("IMPORT_AI_ENABLED", "true").lower() not in {"1", "true", "yes"}:
        return None
    key = os.environ.get("GEMINI_API_KEY") or os.environ.get("GOOGLE_API_KEY")
    if not key:
        return None
    try:
        from pydantic_ai import Agent, BinaryContent
        from pydantic_ai.models.google import GoogleModel
        from pydantic_ai.providers.google import GoogleProvider

        model = GoogleModel(
            os.environ.get("IMPORT_AI_MODEL", "gemini-flash-latest"),
            provider=GoogleProvider(api_key=key),
        )
        instructions = _AI_PROMPT
        if user_categories:
            instructions += (
                "\n- Category: pick the closest of the user's categories. Expense: "
                + ", ".join(user_categories.get("expense", []))
                + ". Income: " + ", ".join(user_categories.get("income", []))
                + ". Infer from the merchant in UPI/card narrations (e.g. Swiggy/Zomato = food, "
                "Blinkit/Zepto = groceries, Uber/Ola/IRCTC = travel). Use Other only if nothing fits."
            )
        agent = Agent(model, output_type=AIExtraction, instructions=instructions)
        result = agent.run_sync([BinaryContent(data=content, media_type=media_type), "Extract the transactions."])
        data: AIExtraction = result.output
    except Exception as exc:  # network, quota, safety block, schema error
        logger.warning("AI import extraction failed, falling back to rules: %s", exc)
        return None

    out = []
    for t in data.transactions[:MAX_ROWS]:
        dt = parse_date_any(t.date)
        if not dt or dt > date.today().replace(year=date.today().year + 1):
            continue
        out.append(_row(dt, Decimal(str(t.amount)), t.type, t.note, t.category or "Other"))
    return out or None
