"""Firebase ID token check for every route except ``/health``.

The app sends ``Authorization: Bearer <Firebase ID token>``; the user id comes
from the verified token, never from the request body.
"""

import logging
from typing import Optional

from fastapi import Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from firebase_app import token_app

logger = logging.getLogger(__name__)

MISSING_TOKEN = "Missing Firebase ID token."
INVALID_TOKEN = "Invalid Firebase ID token."


def verify_token(token: str) -> str:
    """The uid of a valid Firebase ID token. Raises on an invalid one.

    Tests replace this function. Revocation is not checked: that costs an
    Admin API call per request, and a revoked token expires within an hour.
    A few seconds of clock skew are allowed, since PC clocks drift.
    """
    from firebase_admin import auth as firebase_auth

    return firebase_auth.verify_id_token(token, app=token_app(), clock_skew_seconds=10)["uid"]


async def require_uid(authorization: Optional[str] = Header(default=None)) -> str:
    """FastAPI dependency: the signed-in user's uid, or 401."""
    scheme, _, token = (authorization or "").partition(" ")
    token = token.strip()
    if scheme.lower() != "bearer" or not token:
        raise HTTPException(
            status_code=401,
            detail=MISSING_TOKEN,
            headers={"WWW-Authenticate": "Bearer"},
        )
    try:
        # Verification may download Google's public keys: keep it off the event loop.
        return await run_in_threadpool(verify_token, token)
    except Exception as error:  # expired, revoked, wrong project, malformed...
        logger.info("Rejected Firebase ID token: %s", type(error).__name__)
        raise HTTPException(
            status_code=401,
            detail=INVALID_TOKEN,
            headers={"WWW-Authenticate": "Bearer"},
        ) from error
