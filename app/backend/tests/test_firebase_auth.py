import firebase_admin
import pytest
from fastapi import HTTPException

from app.auth import firebase
from app.core.config import settings
from conftest import run_async


def test_production_requires_firebase_credentials(monkeypatch):
    monkeypatch.setattr(firebase_admin, "_apps", {})
    monkeypatch.setattr(settings, "ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "FIREBASE_CREDENTIALS", "")

    with pytest.raises(RuntimeError, match="FIREBASE_CREDENTIALS"):
        firebase.init_firebase()


def test_token_verification_failure_returns_generic_unauthorized(monkeypatch):
    def fail_verification(_token):
        raise RuntimeError("private provider details")

    monkeypatch.setattr(firebase.auth, "verify_id_token", fail_verification)

    with pytest.raises(HTTPException) as exc_info:
        run_async(firebase.get_current_user("Bearer test-token"))

    assert exc_info.value.status_code == 401
    assert "private provider details" not in exc_info.value.detail
