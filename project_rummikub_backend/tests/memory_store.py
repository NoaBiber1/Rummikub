"""An in-memory ``ScoreStore`` for tests, with all-or-nothing transactions."""

import copy
import itertools
from typing import Any, Callable, Optional, TypeVar

from score_store import NOW

T = TypeVar("T")


class MemoryStore:
    def __init__(self, docs: Optional[dict[str, dict[str, Any]]] = None) -> None:
        self.docs: dict[str, dict[str, Any]] = copy.deepcopy(docs or {})
        self._ids = itertools.count(1)

    def get(self, path: str) -> Optional[dict[str, Any]]:
        doc = self.docs.get(path)
        return copy.deepcopy(doc) if doc is not None else None

    def run(self, body: Callable[["_MemoryTransaction"], T]) -> T:
        transaction = _MemoryTransaction(self)
        result = body(transaction)  # an exception drops the buffered writes
        for path, data, merge in transaction.writes:
            self.docs[path] = {**self.docs.get(path, {}), **data} if merge else data
        return result

    def collection(self, name: str) -> dict[str, dict[str, Any]]:
        """Top-level documents of ``name``, by id."""
        prefix = f"{name}/"
        return {
            path[len(prefix):]: doc
            for path, doc in self.docs.items()
            if path.startswith(prefix) and "/" not in path[len(prefix):]
        }


class _MemoryTransaction:
    def __init__(self, store: MemoryStore) -> None:
        self._store = store
        self.writes: list[tuple[str, dict[str, Any], bool]] = []

    def get(self, path: str) -> Optional[dict[str, Any]]:
        assert not self.writes, "Firestore transactions read before they write"
        return self._store.get(path)

    def find(self, collection: str, **equals: Any) -> list[dict[str, Any]]:
        assert not self.writes, "Firestore transactions read before they write"
        return [
            copy.deepcopy(doc)
            for doc in self._store.collection(collection).values()
            if all(doc.get(field) == value for field, value in equals.items())
        ]

    def new_id(self, collection: str) -> str:
        return f"{collection}-{next(self._store._ids)}"

    def set(self, path: str, data: dict[str, Any], merge: bool = False) -> None:
        resolved = {key: "SERVER_TIME" if value is NOW else copy.deepcopy(value) for key, value in data.items()}
        self.writes.append((path, resolved, merge))
