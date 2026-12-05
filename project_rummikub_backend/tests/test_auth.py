"""Every route except /health needs a valid Firebase ID token."""

import pytest
from fastapi.testclient import TestClient

from main import app

client = TestClient(app)

PROTECTED = [
    ("/solve", {"board": [], "rack": []}),
    ("/vision/workflow", {"inputs": {"image": {"type": "base64", "value": "eA=="}}}),
    ("/vision/group", {"predictions": []}),
    ("/arena/submit", {"challenge_id": "sol_x", "board": []}),
]


def test_health_needs_no_token():
    assert client.get("/health").status_code == 200


@pytest.mark.parametrize("path, body", PROTECTED)
def test_no_token_is_401(path, body):
    response = client.post(path, json=body)

    assert response.status_code == 401
    assert response.json()["detail"] == "Missing Firebase ID token."
    assert response.headers["www-authenticate"] == "Bearer"


@pytest.mark.parametrize("header", ["valid-token", "Basic valid-token", "Bearer", "Bearer   "])
def test_a_header_without_a_bearer_token_is_401(header):
    response = client.post("/solve", json={"board": [], "rack": []}, headers={"Authorization": header})

    assert response.status_code == 401
    assert response.json()["detail"] == "Missing Firebase ID token."


@pytest.mark.parametrize("path, body", PROTECTED)
def test_an_invalid_token_is_401(path, body):
    response = client.post(path, json=body, headers={"Authorization": "Bearer expired-token"})

    assert response.status_code == 401
    assert response.json()["detail"] == "Invalid Firebase ID token."


def test_a_valid_token_reaches_the_route():
    response = client.post(
        "/solve", json={"board": [], "rack": []}, headers={"Authorization": "bearer valid-token"}
    )

    assert response.status_code == 200


def test_the_real_check_rejects_a_token_that_is_not_a_jwt(monkeypatch):
    import auth

    monkeypatch.undo()  # the real verify_token, from firebase_admin
    with pytest.raises(Exception):
        auth.verify_token("not-a-jwt")


def test_the_real_check_needs_no_google_credentials(monkeypatch):
    """A PC without `gcloud auth application-default login` can still check tokens."""
    import auth

    monkeypatch.undo()
    monkeypatch.delenv("GOOGLE_APPLICATION_CREDENTIALS", raising=False)
    monkeypatch.setenv("NO_GCE_CHECK", "True")
    import google.auth

    def no_adc(*args, **kwargs):
        raise google.auth.exceptions.DefaultCredentialsError("no ADC")

    monkeypatch.setattr(google.auth, "default", no_adc)

    from firebase_admin import auth as firebase_auth

    with pytest.raises(firebase_auth.InvalidIdTokenError):
        auth.verify_token("not-a-jwt")
