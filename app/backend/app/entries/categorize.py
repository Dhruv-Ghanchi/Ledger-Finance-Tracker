"""Category inference for imported transactions.

Two steps:
1. infer_label(text, txn_type) -> a canonical label ("Food", "Travel", ...) from
   merchant names and keywords found in a narration such as "UPI/SWIGGY/...".
2. resolve(label, note, txn_type, user_categories) -> one of the user's own
   category names, via synonyms, so "Food & Dining" lands in "Food" and
   "Transport" lands in "Travel". Falls back to "Other" only when nothing fits.
"""
from __future__ import annotations

import re
from typing import Iterable, Optional

OTHER = "Other"

# Order matters: first match wins. All patterns are word-bounded.
_EXPENSE_RULES: list[tuple[str, str]] = [
    ("Food", r"swiggy(?!\s*instamart)|zomato|eatsure|dominos?|domino'?s|pizza\s*hut|mcdonald'?s?|kfc|burger\s*king|"
             r"subway|starbucks|cafe\s*coffee\s*day|ccd|haldiram'?s?|barbeque\s*nation|faasos|behrouz|box8|"
             r"restaurant|cafe|coffee|dining|bakery|dhaba|sweets|biryani|thali|canteen|tiffin|food|eatery"),
    ("Groceries", r"swiggy\s*instamart|instamart|blinkit|grofers|zepto|bigbasket|bb\s*now|jiomart|dmart|d\s*mart|"
                  r"reliance\s*(fresh|smart)|more\s*retail|spencers|nature'?s\s*basket|dunzo|milkbasket|"
                  r"grocery|groceries|supermarket|kirana|provision|vegetables?|fruits?|dairy"),
    ("Fuel", r"petrol|diesel|fuel|indian\s*oil|iocl|hpcl|bpcl|bharat\s*petroleum|hindustan\s*petroleum|"
             r"shell|nayara|filling\s*station"),
    ("Travel", r"uber|ola\s*(cabs?|money)?|olacabs|rapido|namma\s*yatri|blusmart|irctc|redbus|makemytrip|mmt|"
               r"goibibo|cleartrip|yatra|ixigo|easemytrip|indigo|air\s*india|vistara|akasa|spicejet|"
               r"metro|fastag|toll|parking|cab|taxi|train|railway|bus|flight|airlines?|travel|oyo"),
    ("Bills", r"electricity|bescom|msedcl|tata\s*power|adani\s*(electricity|gas)|torrent\s*power|"
              r"water\s*bill|piped\s*gas|igl|mgl|broadband|internet|wifi|recharge|prepaid|postpaid|"
              r"airtel|jio|vodafone|vi\s*(prepaid|postpaid)|bsnl|act\s*fibernet|hathway|tata\s*play|dish\s*tv|"
              r"dth|bill\s*pay|billpay|bbps|utility|maintenance|insurance|lic\s*premium"),
    ("Health", r"apollo|pharmeasy|netmeds|1mg|tata\s*1mg|medplus|practo|cult\s*fit|cultfit|"
               r"pharmacy|medical|medicines?|hospital|clinic|doctor|diagnostics?|pathology|chemist|dental|optical"),
    ("Shopping", r"amazon|flipkart|myntra|ajio|meesho|nykaa|tata\s*cliq|snapdeal|croma|reliance\s*digital|"
                 r"decathlon|ikea|lenskart|firstcry|shoppers\s*stop|lifestyle|pantaloons|westside|zudio|"
                 r"max\s*fashion|trends|clothing|apparel|garments?|fashion|footwear|shoes|mall|showroom"),
    ("Entertainment", r"netflix|hotstar|disney|prime\s*video|spotify|youtube\s*premium|sonyliv|zee5|jiocinema|"
                      r"bookmyshow|pvr|inox|cinepolis|district|steam|playstation|xbox|"
                      r"cinema|movies?|concert|gaming|gym|fitness"),
    ("Education", r"byju'?s?|unacademy|udemy|coursera|vedantu|physics\s*wallah|upgrad|"
                  r"school|college|university|tuition|coaching|course|exam\s*fee|stationery|books?"),
    ("Rent", r"rent|nobroker|house\s*rent|pg\s*rent"),
    ("Investment", r"zerodha|groww|upstox|angel\s*one|kuvera|coin\s*by|mutual\s*fund|sip|nps|ppf|"
                   r"indian\s*clearing|iccl|nse|bse"),
]

_INCOME_RULES: list[tuple[str, str]] = [
    ("Salary", r"salary|sal\s*cr|payroll|wages|stipend"),
    ("Investment", r"dividend|interest|int\.?\s*pd|int\s*credit|redemption|maturity|zerodha|groww|upstox"),
    ("Business Income", r"invoice|client|consult|freelance|razorpay\s*settlement|settlement|payout"),
]

# Canonical label -> user category names to try, in order.
_SYNONYMS: dict[str, list[str]] = {
    "Food": ["Food", "Food & Dining", "Dining", "Restaurants", "Eating Out", "Food & Drinks"],
    "Groceries": ["Groceries", "Grocery", "Food & Groceries", "Food"],
    "Fuel": ["Fuel", "Petrol", "Transport", "Transportation", "Travel", "Vehicle"],
    "Travel": ["Travel", "Transport", "Transportation", "Commute", "Cab"],
    "Bills": ["Bills", "Bills & Utilities", "Utilities", "Recharge"],
    "Health": ["Health", "Healthcare", "Medical", "Medicine", "Fitness"],
    "Shopping": ["Shopping", "Clothing", "Online Shopping"],
    "Entertainment": ["Entertainment", "Subscriptions", "Movies", "Leisure"],
    "Education": ["Education", "Fees", "Books"],
    "Rent": ["Rent", "Housing", "Home", "Bills"],
    "Investment": ["Investment", "Investments", "Savings"],
    "Salary": ["Salary", "Income"],
    "Business Income": ["Business Income", "Business", "Freelance"],
}

# Labels other code or the AI may produce, mapped to a canonical label.
_ALIASES: dict[str, str] = {
    "food & dining": "Food", "dining": "Food", "restaurants": "Food", "food": "Food",
    "groceries": "Groceries", "grocery": "Groceries",
    "fuel": "Fuel", "petrol": "Fuel",
    "transport": "Travel", "transportation": "Travel", "travel": "Travel", "commute": "Travel",
    "bills & utilities": "Bills", "utilities": "Bills", "bills": "Bills", "recharge": "Bills",
    "healthcare": "Health", "health": "Health", "medical": "Health",
    "shopping": "Shopping", "entertainment": "Entertainment", "subscriptions": "Entertainment",
    "education": "Education", "rent": "Rent",
    "investment": "Investment", "investments": "Investment",
    "salary": "Salary", "business income": "Business Income",
}

_COMPILED = {
    "expense": [(label, re.compile(rf"\b(?:{pat})\b", re.IGNORECASE)) for label, pat in _EXPENSE_RULES],
    "income": [(label, re.compile(rf"\b(?:{pat})\b", re.IGNORECASE)) for label, pat in _INCOME_RULES],
}


def infer_label(text: str, txn_type: str = "expense") -> str:
    """Canonical label from merchant names / keywords, or "Other"."""
    text = re.sub(r"[/_*|\\-]+", " ", text or "")  # split UPI/SWIGGY/... into words
    rules = _COMPILED["income" if txn_type == "income" else "expense"]
    for label, rx in rules:
        if rx.search(text):
            return label
    return OTHER


def resolve(label: Optional[str], note: str, txn_type: str,
            user_categories: Optional[dict[str, Iterable[str]]]) -> str:
    """Map a suggested label onto one of the user's category names for txn_type."""
    names = list((user_categories or {}).get(txn_type, []))
    if not names:
        return (label or "").strip() or infer_label(note, txn_type)
    by_lower = {n.lower(): n for n in names}
    label = (label or "").strip()

    # 1. Already one of the user's categories (and not the catch-all).
    if label and label.lower() != OTHER.lower() and label.lower() in by_lower:
        return by_lower[label.lower()]

    # 2. Merchant in the narration beats a vague label; else canonicalise the label.
    canon = infer_label(note, txn_type)
    if canon == OTHER and label:
        canon = _ALIASES.get(label.lower(), OTHER)
    for candidate in _SYNONYMS.get(canon, [canon]):
        if candidate.lower() in by_lower:
            return by_lower[candidate.lower()]

    # 3. Catch-all.
    return by_lower.get(OTHER.lower(), "")
