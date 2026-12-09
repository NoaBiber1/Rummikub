"""Every route but /health needs a Firebase ID token. Route tests run as a
signed-in test user; tests/test_auth.py checks the token itself."""

import pytest

import auth

TEST_UID = "test-user"


@pytest.fixture(autouse=True)
def signed_in(monkeypatch):
    def verify(token: str) -> str:
        if token != "valid-token":
            raise ValueError("bad token")
        return TEST_UID

    monkeypatch.setattr(auth, "verify_token", verify)


AUTH = {"Authorization": "Bearer valid-token"}
