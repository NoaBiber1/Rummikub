"""The real Firestore adapter, against the Firestore emulator.

Skipped unless FIRESTORE_EMULATOR_HOST is set. From the repo root:

    cd Project-Rummikub_frontend/firestore_rules_test && npm install
    npx firebase emulators:exec --only firestore --project demo-rummikub \
        "cd ../../project_rummikub_backend && pytest tests/test_firestore_store.py"
"""

import os
import uuid

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("FIRESTORE_EMULATOR_HOST"), reason="needs the Firestore emulator"
)

from models import GameState, Move, Set  # noqa: E402
from score_records import record_solve, submit_arena_attempt  # noqa: E402
from score_store import NOW, FirestoreStore  # noqa: E402


@pytest.fixture
def store():
    from google.auth.credentials import AnonymousCredentials
    from google.cloud import firestore

    client = firestore.Client(project="demo-rummikub", credentials=AnonymousCredentials())
    return FirestoreStore(client)


def tile(tile_id, color, value):
    return {"id": tile_id, "color": color, "value": value}


def test_reads_writes_and_queries_in_a_transaction(store):
    uid = f"u-{uuid.uuid4().hex}"

    def write(tx):
        assert tx.get(f"users/{uid}") is None
        attempt = tx.new_id("arena_attempts")
        tx.set(f"arena_attempts/{attempt}", {"user_id": uid, "challenge_id": "c", "tiles_dropped": 2, "timestamp": NOW})
        tx.set(f"users/{uid}", {"total_tiles_dropped": 2}, merge=True)
        return attempt

    attempt = store.run(write)

    saved = store.get(f"arena_attempts/{attempt}")
    assert saved["tiles_dropped"] == 2
    assert saved["timestamp"] is not None  # the server's time
    assert store.run(lambda tx: [a["tiles_dropped"] for a in tx.find("arena_attempts", user_id=uid, challenge_id="c")]) == [2]
    assert store.run(lambda tx: tx.find("arena_attempts", user_id=uid, challenge_id="other")) == []


def test_a_failed_transaction_writes_nothing(store):
    uid = f"u-{uuid.uuid4().hex}"

    def write(tx):
        tx.set(f"users/{uid}", {"total_tiles_dropped": 99})
        raise ValueError("stop")

    with pytest.raises(ValueError):
        store.run(write)
    assert store.get(f"users/{uid}") is None


def test_solve_then_arena_end_to_end(store):
    uid = f"u-{uuid.uuid4().hex}"
    rack = [tile("r10", "RED", 10), tile("y2", "YELLOW", 2)]
    before = GameState.model_validate(
        {"board": [{"id": "s", "type": "RUN", "tiles": [tile("r7", "RED", 7), tile("r8", "RED", 8), tile("r9", "RED", 9)]}],
         "rack": rack}
    )
    run = Set.model_validate({"id": "s", "type": "RUN", "tiles": [*before.board[0].model_dump()["tiles"], rack[0]]})
    move = Move(id=1, tiles_used_from_rack=1, value_sum=10, board=[run], remaining_rack=[before.rack[1]])

    record = record_solve(store, uid, before, [move])
    assert store.get(f"users/{uid}") is None  # solving credits nothing

    # Another player plays the published challenge.
    other = f"u-{uuid.uuid4().hex}"
    attempt = submit_arena_attempt(store, other, record.challenge_id, [run])
    # Placing as many tiles as the algorithm is a match, not a win.
    assert (attempt.tiles_placed, attempt.score, attempt.points_added, attempt.practice) == (1, 0, 0, False)
    assert store.get(f"users/{other}") == {
        "tiles_beating_algorithm": 0,
        "challenges_beaten": 0,
        "challenges_matched": 1,
    }
    # The solver's own player has seen the answer: practice.
    assert submit_arena_attempt(store, uid, record.challenge_id, [run]).practice is True


def test_a_local_run_saves_through_get_store_also_after_a_time_out(monkeypatch):
    """What /solve does on a PC without Google credentials: the store comes
    from ``get_store`` (the emulator), and a timed-out best move is saved to
    history and published like any other."""
    import score_store

    monkeypatch.setattr(score_store, "_store", None)
    local = score_store.get_store()
    uid = f"u-{uuid.uuid4().hex}"
    # A tile no other test uses, so the challenge is this test's own.
    spare = tile(f"x-{uuid.uuid4().hex}", "BLACK", 13)
    rack = [tile("r10", "RED", 10), spare]
    reds = [tile("r7", "RED", 7), tile("r8", "RED", 8), tile("r9", "RED", 9)]
    before = GameState.model_validate({"board": [{"id": "s", "type": "RUN", "tiles": reds}], "rack": rack})
    run = Set.model_validate({"id": "s", "type": "RUN", "tiles": [*reds, rack[0]]})
    move = Move(id=1, tiles_used_from_rack=1, value_sum=10, board=[run], remaining_rack=[before.rack[1]])

    record = record_solve(local, uid, before, [move], timed_out=True)

    history = local.get(f"games_history/{record.history_id}")
    assert (history["user_id"], history["tiles_dropped"], history["timed_out"]) == (uid, 1, True)
    published = local.get(f"global_arena/{record.challenge_id}")
    assert published["algorithm_score"] == 1
    assert "timed_out" not in published
