from conftest import run_async


def test_health_checks_report_live_and_database_ready(client):
    live = run_async(client.get("/health/live"))
    ready = run_async(client.get("/health/ready"))

    assert live.status_code == 200
    assert live.json() == {"status": "ok"}
    assert ready.status_code == 200
    assert ready.json() == {"status": "ready"}


def test_readiness_fails_when_database_is_not_connected(client):
    from app.core.db import db

    original_factory = db.session_factory
    db.session_factory = None
    try:
        response = run_async(client.get("/health/ready"))
    finally:
        db.session_factory = original_factory

    assert response.status_code == 503
    assert response.json() == {"detail": "Service unavailable"}
