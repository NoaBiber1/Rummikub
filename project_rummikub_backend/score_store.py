"""Where scores are stored: Firestore, written with admin credentials.

The scoring code in ``score_records.py`` only sees the small ``Transaction``
interface below, so tests run it against ``tests/memory_store.py`` and the
real store stays a thin adapter.
"""

import os
from typing import Any, Callable, Optional, Protocol, TypeVar

T = TypeVar("T")

# Placeholder for "the server's time" in written documents; each store
# replaces it (Firestore: SERVER_TIMESTAMP).
NOW = object()


class StoreUnavailable(Exception):
    """Firestore could not be reached, or the server has no credentials for it."""


class Transaction(Protocol):
    def get(self, path: str) -> Optional[dict[str, Any]]:
        """The document at ``path`` (``collection/id/...``), or None."""

    def find(self, collection: str, **equals: Any) -> list[dict[str, Any]]:
        """Documents of a top-level collection whose fields equal ``equals``."""

    def new_id(self, collection: str) -> str:
        """A fresh document id in ``collection``."""

    def set(self, path: str, data: dict[str, Any], merge: bool = False) -> None:
        """Write a document when the transaction commits. Reads come first."""


class ScoreStore(Protocol):
    def get(self, path: str) -> Optional[dict[str, Any]]:
        """Read one document outside a transaction."""

    def run(self, body: Callable[[Transaction], T]) -> T:
        """Run ``body`` in one transaction: all of its writes happen, or none."""


class FirestoreStore:
    def __init__(self, client) -> None:
        self._client = client

    def get(self, path: str) -> Optional[dict[str, Any]]:
        with _unavailable_on_error():
            snapshot = self._client.document(path).get()
        return snapshot.to_dict() if snapshot.exists else None

    def run(self, body: Callable[[Transaction], T]) -> T:
        from google.cloud import firestore

        @firestore.transactional
        def in_transaction(transaction):
            return body(_FirestoreTransaction(self._client, transaction))

        with _unavailable_on_error():
            return in_transaction(self._client.transaction())


class _FirestoreTransaction:
    def __init__(self, client, transaction) -> None:
        self._client = client
        self._transaction = transaction

    def get(self, path: str) -> Optional[dict[str, Any]]:
        snapshot = self._client.document(path).get(transaction=self._transaction)
        return snapshot.to_dict() if snapshot.exists else None

    def find(self, collection: str, **equals: Any) -> list[dict[str, Any]]:
        from google.cloud.firestore_v1.base_query import FieldFilter

        query = self._client.collection(collection)
        for field, value in equals.items():
            query = query.where(filter=FieldFilter(field, "==", value))
        return [snapshot.to_dict() for snapshot in query.stream(transaction=self._transaction)]

    def new_id(self, collection: str) -> str:
        return self._client.collection(collection).document().id

    def set(self, path: str, data: dict[str, Any], merge: bool = False) -> None:
        from google.cloud import firestore

        resolved = {key: firestore.SERVER_TIMESTAMP if value is NOW else value for key, value in data.items()}
        self._transaction.set(self._client.document(path), resolved, merge=merge)


class _unavailable_on_error:
    """Turn Google API and credential errors into ``StoreUnavailable``."""

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        if exc is None:
            return False
        from google.api_core import exceptions as api_exceptions
        from google.auth import exceptions as auth_exceptions

        if isinstance(exc, (api_exceptions.GoogleAPIError, auth_exceptions.GoogleAuthError)):
            raise StoreUnavailable(str(exc)) from exc
        return False


_store: Optional[ScoreStore] = None


def get_store() -> ScoreStore:
    """FastAPI dependency: the Firestore store, created on first use. Tests override it."""
    global _store
    if _store is None:
        try:
            if os.environ.get("FIRESTORE_EMULATOR_HOST"):
                # A local run: the Firestore emulator, which needs no Google
                # credentials (run_dev.ps1 and run_demo.ps1 start it on a PC
                # that has none).
                from google.auth.credentials import AnonymousCredentials
                from google.cloud import firestore as emulator_firestore

                from firebase_app import PROJECT_ID

                client = emulator_firestore.Client(project=PROJECT_ID, credentials=AnonymousCredentials())
            else:
                from firebase_admin import firestore

                from firebase_app import firebase_app

                client = firestore.client(firebase_app())
            _store = FirestoreStore(client)
        except Exception as error:  # no credentials, no project...
            raise StoreUnavailable(str(error)) from error
    return _store
