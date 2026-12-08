from decimal import Decimal, InvalidOperation
from typing import Any


RUPEE_QUANTUM = Decimal("0.01")
MAX_RUPEES = Decimal("9999999999999999.99")


def parse_rupees(value: Any) -> Decimal:
    try:
        amount = Decimal(str(value))
    except (InvalidOperation, ValueError) as exc:
        raise ValueError("amount must be a valid rupee value") from exc

    if not amount.is_finite() or amount <= 0:
        raise ValueError("amount must be greater than 0")
    if amount > MAX_RUPEES:
        raise ValueError("amount exceeds the supported rupee limit")
    try:
        if amount.quantize(RUPEE_QUANTUM) != amount:
            raise ValueError("amount cannot have more than two decimal places")
    except InvalidOperation as exc:
        raise ValueError("amount exceeds the supported rupee limit") from exc
    return amount


def validate_rupee_amount(value: Any) -> float:
    return float(parse_rupees(value))


def json_numbers(value: Any) -> Any:
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, dict):
        return {key: json_numbers(item) for key, item in value.items()}
    if isinstance(value, list):
        return [json_numbers(item) for item in value]
    return value
