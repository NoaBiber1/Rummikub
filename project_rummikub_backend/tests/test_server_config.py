"""The settings Cloud Run relies on: body size cap, CORS, model preload."""

from fastapi.testclient import TestClient

from conftest import AUTH
import main

client = TestClient(main.app, headers=AUTH)


def test_a_body_over_the_cap_is_refused_before_the_route(monkeypatch):
    monkeypatch.setattr(main, "MAX_BODY_BYTES", 10)

    response = client.post(
        "/vision/workflow",
        content=b"x" * 11,
        headers={"content-type": "image/jpeg"},
    )

    assert response.status_code == 413


def test_a_body_at_the_cap_gets_through(monkeypatch):
    monkeypatch.setattr(main, "MAX_BODY_BYTES", 1024)

    response = client.post("/solve", json={"board": [], "rack": []})

    assert response.status_code == 200


def test_empty_state_solves_for_the_deploy_smoke_test():
    response = client.post("/solve", json={"board": [], "rack": []})

    assert response.status_code == 200
    assert response.json()["moves"] == []
    assert response.json()["timed_out"] is False
    assert response.json()["is_valid"] is True


def test_cors_allows_any_origin_without_credentials():
    response = client.options(
        "/solve",
        headers={
            "Origin": "http://localhost:5000",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "content-type",
        },
    )

    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == "*"
    assert "access-control-allow-credentials" not in response.headers


def _start_app(monkeypatch, **env) -> list[str]:
    calls: list[str] = []
    monkeypatch.setattr(main, "_LOCAL_PIPELINE_AVAILABLE", True)
    monkeypatch.setattr(
        main, "_warm_up_pipeline", lambda: calls.append("warm"), raising=False
    )
    for name in ("PRELOAD_MODELS", "DETECTOR_WEIGHTS", "CLS_WEIGHTS"):
        monkeypatch.delenv(name, raising=False)
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    with TestClient(main.app):  # runs the lifespan
        pass
    return calls


def test_models_load_at_startup_when_asked(monkeypatch):
    calls = _start_app(
        monkeypatch,
        PRELOAD_MODELS="1",
        DETECTOR_WEIGHTS="det.pt",
        CLS_WEIGHTS="cls.pt",
    )

    assert calls == ["warm"]


def test_no_preload_by_default_or_without_weights(monkeypatch):
    assert _start_app(monkeypatch, DETECTOR_WEIGHTS="d", CLS_WEIGHTS="c") == []
    assert _start_app(monkeypatch, PRELOAD_MODELS="1") == []
