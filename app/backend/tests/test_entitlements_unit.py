from datetime import datetime, timedelta, timezone

from app.subscriptions.checker import user_has_premium_access


def test_cancelled_subscription_retains_access_until_expiry():
    now = datetime.now(timezone.utc)
    user = {
        "plan": "monthly",
        "subscription_status": "cancelled",
        "subscription_expiry": (now + timedelta(days=3)).isoformat(),
    }

    assert user_has_premium_access(user, now) is True


def test_cancelled_subscription_expires_at_period_end():
    now = datetime.now(timezone.utc)
    user = {
        "plan": "yearly",
        "subscription_status": "cancelled",
        "subscription_expiry": (now - timedelta(seconds=1)).isoformat(),
    }

    assert user_has_premium_access(user, now) is False
