"""The Firebase Admin app the backend shares between token checks and Firestore.

On Cloud Run the service account's own credentials are used (it needs the
Cloud Datastore User role). Locally, run ``gcloud auth application-default
login`` once for the Firestore writes. Token checks need no credentials, only
the project id, so they use an app of their own (``token_app``).
"""

import os
import threading

import firebase_admin
from firebase_admin import credentials

# The Firebase project the app signs in to (Project-Rummikub_frontend/.firebaserc).
PROJECT_ID = (
    os.environ.get("FIREBASE_PROJECT_ID")
    or os.environ.get("GOOGLE_CLOUD_PROJECT")
    or "rummikub-solver-360e1"
)

_lock = threading.Lock()


def firebase_app() -> firebase_admin.App:
    """The default Admin app, created on first use (credentials load lazily)."""
    with _lock:
        try:
            return firebase_admin.get_app()
        except ValueError:
            return firebase_admin.initialize_app(options={"projectId": PROJECT_ID})


class _NoCredentials(credentials.Base):
    """Checking an ID token only needs Google's public keys. The Admin SDK's
    auth client still loads the app's credentials when it is created, so
    without this a machine with no Google credentials rejects every token."""

    def get_credential(self):
        from google.auth.credentials import AnonymousCredentials

        return AnonymousCredentials()


_TOKEN_APP = "token-check"


def token_app() -> firebase_admin.App:
    """An Admin app for ``auth.verify_id_token`` only: no credentials needed."""
    with _lock:
        try:
            return firebase_admin.get_app(_TOKEN_APP)
        except ValueError:
            return firebase_admin.initialize_app(
                _NoCredentials(), options={"projectId": PROJECT_ID}, name=_TOKEN_APP
            )
