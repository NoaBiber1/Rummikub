"""POST /solve with record: true saves the game, publishes the challenge and
credits the leaderboard on the server."""

import pytest
from fastapi.testclient import TestClient

import score_store
from challenge_scoring import challenge_id, position_id
from conftest import AUTH, TEST_UID
from main import app
from memory_store import MemoryStore
from models import GameState
from score_store import StoreUnavailable

client = TestClient(app, headers=AUTH)


def tile(tile_id, color, value):
    return {"id": tile_id, "color": color, "value": value}


STATE = {
    "board": [{"id": "reds", "type": "RUN", "tiles": [tile("r7", "RED", 7), tile("r8", "RED", 8), tile("r9", "RED", 9)]}],
    "rack": [tile("r10", "RED", 10), tile("j1", "JOKER", 0), tile("y2", "YELLOW", 2)],
}
CHALLENGE = challenge_id(GameState.model_validate(STATE))
POSITION = position_id(GameState.model_validate(STATE))


@pytest.fixture
def store(monkeypatch):
    memory = MemoryStore({f"users/{TEST_UID}": {"display_name": "Noa", "total_tiles_dropped": 10}})
    monkeypatch.setattr(score_store, "_store", memory)
    return memory


def solve(state=STATE, **extra):
    return client.post("/solve", json={**state, **extra})


def test_without_record_nothing_is_written(store):
    before = dict(store.docs)

    body = solve().json()

    assert body["record"] is None
    assert store.docs == before


def test_record_saves_publishes_and_credits(store):
    response = solve(record=True)

    assert response.status_code == 200
    body = response.json()
    record = body["record"]
    assert record == {
        "history_id": record["history_id"],
        "challenge_id": CHALLENGE,
        "points_added": 2,
        "total_tiles_dropped": 12,
    }
    history = store.collection("games_history")[record["history_id"]]
    assert history["user_id"] == TEST_UID
    assert history["source"] == "solver"
    assert history["tiles_dropped"] == 2
    assert history["before_state"] == STATE
    assert history["after_state"]["board"] == body["moves"][0]["board"]
    assert history["solution_steps"] == body["moves"][0]["solution_steps"]
    published = store.get(f"global_arena/{CHALLENGE}")
    assert published["algorithm_score"] == 2
    assert published["initial_state"] == STATE
    assert published["source"] == "solver"
    assert published["title"] == "Solver: 1 sets, 3 rack → 2"
    assert published["fingerprint"] == CHALLENGE.removeprefix("sol_")
    assert "first_meld" not in published
    assert store.get(f"users/{TEST_UID}/positions/{POSITION}")["solver_best"] == 2
    assert store.get(f"users/{TEST_UID}")["total_tiles_dropped"] == 12


def test_solving_the_same_position_again_adds_nothing(store):
    solve(record=True)
    renamed = {
        "board": [{**STATE["board"][0], "id": "other"}],
        "rack": [{**t, "id": t["id"] + "-b"} for t in STATE["rack"]],
    }

    record = solve(renamed, record=True).json()["record"]

    assert record["challenge_id"] == CHALLENGE
    assert (record["points_added"], record["total_tiles_dropped"]) == (0, 12)
    assert len(store.collection("games_history")) == 2
    assert len(store.collection("global_arena")) == 1


def test_a_better_published_solution_is_kept(store):
    store.docs[f"global_arena/{CHALLENGE}"] = {
        "initial_state": {"board": [], "rack": []},
        "algorithm_score": 3,
        "algorithm_after_state": {"board": [], "rack": []},
        "created_at": "old",
    }

    solve(record=True)

    assert store.get(f"global_arena/{CHALLENGE}")["algorithm_score"] == 3


def test_a_lower_old_score_is_replaced(store):
    store.docs[f"global_arena/{CHALLENGE}"] = {"algorithm_score": 1, "created_at": "old"}

    solve(record=True)

    published = store.get(f"global_arena/{CHALLENGE}")
    assert published["algorithm_score"] == 2
    assert published["created_at"] == "old"


def test_a_first_meld_is_its_own_challenge(store):
    state = {"board": [], "rack": [tile(f"r{v}", "RED", v) for v in (10, 11, 12)]}

    record = solve(state, record=True, first_meld=True).json()["record"]

    assert record["challenge_id"].startswith("open_")
    assert store.get(f"global_arena/{record['challenge_id']}")["first_meld"] is True


def test_a_move_that_places_nothing_is_saved_but_not_published(store):
    state = {"board": [], "rack": [tile("y2", "YELLOW", 2)]}

    record = solve(state, record=True).json()["record"]

    assert record["challenge_id"] is None
    assert record["points_added"] == 0
    assert store.collection("global_arena") == {}
    assert len(store.collection("games_history")) == 1


def test_storage_down_still_solves_without_a_record(monkeypatch):
    def down():
        raise StoreUnavailable("no credentials")

    monkeypatch.setattr(score_store, "get_store", down)

    response = solve(record=True)

    assert response.status_code == 200
    body = response.json()
    assert body["record"] is None
    assert body["is_valid"] is True
    assert body["moves"][0]["tiles_used_from_rack"] >= 1


def test_an_invalid_board_writes_nothing(store):
    before = dict(store.docs)
    bad = {"board": [{"id": "bad", "type": "RUN", "tiles": [tile("a", "RED", 1)]}], "rack": []}

    assert solve(bad, record=True).status_code == 400
    assert store.docs == before


def _timed_out_solve(monkeypatch, moves):
    import main

    monkeypatch.setattr(main, "solve_rummikub", lambda state, first_meld=False: (moves, True))


def test_a_timed_out_move_is_saved_and_published_like_any_other(store, monkeypatch):
    from models import Move, Set

    before = GameState.model_validate(STATE)
    run = Set.model_validate({**STATE["board"][0], "tiles": [*STATE["board"][0]["tiles"], STATE["rack"][0]]})
    move = Move(id=1, tiles_used_from_rack=1, value_sum=10, board=[run], remaining_rack=before.rack[1:])
    _timed_out_solve(monkeypatch, [move])

    body = solve(record=True).json()

    assert body["timed_out"] is True
    record = body["record"]
    assert record["challenge_id"] == CHALLENGE
    assert record["points_added"] == 1
    history = store.collection("games_history")[record["history_id"]]
    assert history["timed_out"] is True
    assert history["tiles_dropped"] == 1
    # A regular challenge: the fields a solve that finished publishes, and no
    # time-out flag.
    published = store.get(f"global_arena/{CHALLENGE}")
    assert published["algorithm_score"] == 1
    assert published["initial_state"] == STATE
    assert published["algorithm_after_state"]["board"] == body["moves"][0]["board"]
    assert set(published) == {
        "title",
        "initial_state",
        "algorithm_score",
        "algorithm_after_state",
        "source",
        "fingerprint",
        "updated_at",
        "created_at",
    }


def test_a_time_out_with_no_move_saves_nothing(store, monkeypatch):
    before = dict(store.docs)
    _timed_out_solve(monkeypatch, [])

    body = solve(record=True).json()

    assert body["timed_out"] is True
    assert body["record"] is None
    assert store.docs == before


def test_with_the_firestore_emulator_the_store_needs_no_google_credentials(monkeypatch):
    """A local run: run_dev.ps1 / run_demo.ps1 set FIRESTORE_EMULATOR_HOST."""
    import google.auth
    from firebase_app import PROJECT_ID

    def no_credentials(*args, **kwargs):
        raise google.auth.exceptions.DefaultCredentialsError("none on this PC")

    monkeypatch.setattr(google.auth, "default", no_credentials)
    monkeypatch.setattr(score_store, "_store", None)
    monkeypatch.setenv("FIRESTORE_EMULATOR_HOST", "127.0.0.1:8686")

    store = score_store.get_store()

    assert isinstance(store, score_store.FirestoreStore)
    assert store._client.project == PROJECT_ID
