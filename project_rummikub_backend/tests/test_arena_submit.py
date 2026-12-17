"""POST /arena/submit: the server scores Arena attempts and records them."""

import pytest
from fastapi.testclient import TestClient

import score_store
from challenge_scoring import position_id
from conftest import AUTH, TEST_UID
from main import app
from memory_store import MemoryStore
from models import GameState
from score_store import StoreUnavailable

client = TestClient(app, headers=AUTH)

CHALLENGE_ID = "sol_challenge"


def tile(tile_id, color, value):
    return {"id": tile_id, "color": color, "value": value}


def run(set_id, *tiles):
    return {"id": set_id, "type": "RUN", "tiles": list(tiles)}


R4, R5, R6 = tile("r4", "RED", 4), tile("r5", "RED", 5), tile("r6", "RED", 6)
R7 = tile("r7", "RED", 7)
B9, K9, Y9 = tile("b9", "BLUE", 9), tile("k9", "BLACK", 9), tile("y9", "YELLOW", 9)
X1 = tile("x1", "BLUE", 1)

INITIAL = {"board": [run("set-1", R4, R5, R6)], "rack": [R7, B9, K9, Y9, X1]}
# Placing all four tiles: r7 on the run, and a new group of 9s.
FOUR = [run("set-1", R4, R5, R6, R7), {"id": "set-2", "type": "GROUP", "tiles": [B9, K9, Y9]}]
ONE = [run("set-1", R4, R5, R6, R7)]


def challenge(**extra):
    return {
        "initial_state": INITIAL,
        "algorithm_score": 3,
        "algorithm_after_state": {"board": FOUR, "rack": [X1]},
        "source": "solver",
        **extra,
    }


@pytest.fixture
def store(monkeypatch):
    memory = MemoryStore(
        {
            f"global_arena/{CHALLENGE_ID}": challenge(),
            f"users/{TEST_UID}": {"display_name": "Noa", "total_tiles_dropped": 37},
        }
    )
    monkeypatch.setattr(score_store, "_store", memory)
    return memory


def submit(board, challenge_id=CHALLENGE_ID):
    return client.post("/arena/submit", json={"challenge_id": challenge_id, "board": board})


def test_a_legal_board_is_scored_and_recorded(store):
    response = submit(FOUR)

    assert response.status_code == 200
    body = response.json()
    assert body == {
        "attempt_id": body["attempt_id"],
        "challenge_id": CHALLENGE_ID,
        "tiles_placed": 4,
        "algorithm_score": 3,
        "score": 1,
        "beat_algorithm": True,
        "previous_best": 0,
        "points_added": 4,
        "tiles_beating_algorithm": 4,
        "practice": False,
    }
    attempt = store.collection("arena_attempts")[body["attempt_id"]]
    assert attempt["user_id"] == TEST_UID
    assert attempt["tiles_dropped"] == 4
    assert attempt["beat_algorithm"] is True
    assert attempt["before_state"] == INITIAL
    assert [t["id"] for t in attempt["after_state"]["rack"]] == ["x1"]
    [history] = store.collection("games_history").values()
    assert history["source"] == "arena"
    assert history["challenge_id"] == CHALLENGE_ID
    assert history["algorithm_after_state"] == {"board": FOUR, "rack": [X1]}
    # The new fields are added; the old total is left as it was.
    assert store.get(f"users/{TEST_UID}") == {
        "display_name": "Noa",
        "total_tiles_dropped": 37,
        "tiles_beating_algorithm": 4,
        "challenges_beaten": 1,
        "challenges_matched": 0,
    }


def test_the_user_comes_from_the_token_not_the_body(store):
    response = client.post(
        "/arena/submit",
        json={"challenge_id": CHALLENGE_ID, "board": FOUR, "user_id": "someone-else"},
    )

    assert response.status_code == 200
    [attempt] = store.collection("arena_attempts").values()
    assert attempt["user_id"] == TEST_UID


def leaderboard(store):
    user = store.get(f"users/{TEST_UID}") or {}
    return tuple(user.get(field) for field in ("tiles_beating_algorithm", "challenges_beaten", "challenges_matched"))


def test_a_tie_is_not_a_win_but_counts_as_matched(store):
    store.docs[f"global_arena/{CHALLENGE_ID}"]["algorithm_score"] = 4

    body = submit(FOUR).json()

    assert body["score"] == 0
    assert body["beat_algorithm"] is False
    assert (body["points_added"], body["tiles_beating_algorithm"]) == (0, 0)
    assert leaderboard(store) == (0, 0, 1)
    # Matching it again changes nothing.
    submit(FOUR)
    assert leaderboard(store) == (0, 0, 1)


def test_a_loss_adds_nothing(store):
    body = submit(ONE).json()

    assert (body["points_added"], body["tiles_beating_algorithm"]) == (0, 0)
    assert store.get(f"users/{TEST_UID}") == {"display_name": "Noa", "total_tiles_dropped": 37}


def test_a_win_after_a_match_moves_the_challenge_to_beaten(store):
    store.docs[f"global_arena/{CHALLENGE_ID}"]["algorithm_score"] = 1
    submit(ONE)
    assert leaderboard(store) == (0, 0, 1)

    body = submit(FOUR).json()

    assert (body["previous_best"], body["points_added"], body["tiles_beating_algorithm"]) == (0, 4, 4)
    assert leaderboard(store) == (4, 1, 0)


def test_replays_add_only_a_better_win(store):
    store.docs[f"global_arena/{CHALLENGE_ID}"]["algorithm_score"] = 0
    assert submit(ONE).json()["points_added"] == 1

    again = submit(ONE).json()
    assert (again["previous_best"], again["points_added"], again["tiles_beating_algorithm"]) == (1, 0, 1)

    better = submit(FOUR).json()
    assert (better["previous_best"], better["points_added"], better["tiles_beating_algorithm"]) == (1, 3, 4)

    assert submit(FOUR).json()["points_added"] == 0
    assert len(store.collection("arena_attempts")) == 4
    assert leaderboard(store) == (4, 1, 0)


def test_wins_on_different_challenges_add_up(store):
    store.docs["global_arena/sol_other"] = challenge(algorithm_score=0)

    submit(FOUR)
    body = submit(ONE, challenge_id="sol_other").json()

    assert body["tiles_beating_algorithm"] == 5
    assert leaderboard(store) == (5, 2, 0)


def test_a_position_solved_with_solve_is_practice(store):
    position = position_id(GameState.model_validate(INITIAL))
    store.docs[f"users/{TEST_UID}/positions/{position}"] = {"solver_best": 4}

    body = submit(FOUR).json()

    assert body["practice"] is True
    assert body["points_added"] == 0
    assert body["tiles_beating_algorithm"] == 0
    [attempt] = store.collection("arena_attempts").values()
    assert attempt["practice"] is True
    assert store.get(f"users/{TEST_UID}") == {"display_name": "Noa", "total_tiles_dropped": 37}


def test_a_player_from_before_keeps_their_earlier_wins(store):
    # An attempt from before the leaderboard fields existed: a win with 4.
    store.docs["global_arena/sol_other"] = challenge(algorithm_score=0)
    store.docs["arena_attempts/old"] = {
        "challenge_id": "sol_other",
        "user_id": TEST_UID,
        "tiles_dropped": 4,
        "algorithm_score": 0,
        "practice": False,
    }

    body = submit(ONE).json()  # a loss on this challenge

    assert body["tiles_beating_algorithm"] == 4
    assert leaderboard(store) == (4, 1, 0)
    assert store.get(f"users/{TEST_UID}")["total_tiles_dropped"] == 37


def test_a_new_player_gets_a_total(store):
    del store.docs[f"users/{TEST_UID}"]

    body = submit(FOUR).json()

    assert body["tiles_beating_algorithm"] == 4
    assert store.get(f"users/{TEST_UID}") == {
        "tiles_beating_algorithm": 4,
        "challenges_beaten": 1,
        "challenges_matched": 0,
    }


@pytest.mark.parametrize(
    "board, detail",
    [
        ([run("set-1", R4, R5, R6), run("set-2", R7, B9)], "Set 2 is invalid"),
        ([run("set-2", R5, R6, R7)], "Tiles that were on the board cannot be removed."),
        # A rack tile whose color changed.
        (
            [run("set-1", R4, R5, R6), {"id": "set-2", "type": "GROUP", "tiles": [B9, K9, tile("y9", "RED", 9)]}],
            "Tile y9 is not part of this challenge.",
        ),
        ([run("set-1", R4, R5, R6, tile("zz", "RED", 7))], "Tile zz is not part of this challenge."),
    ],
)
def test_an_illegal_board_is_400_and_writes_nothing(store, board, detail):
    before = dict(store.docs)

    response = submit(board)

    assert response.status_code == 400
    if detail:
        assert response.json()["detail"].startswith(detail)
    assert store.docs == before


def test_a_duplicated_tile_is_400(store):
    sevens = {"id": "set-3", "type": "GROUP", "tiles": [R7, tile("b7", "BLUE", 7), tile("k7", "BLACK", 7)]}

    response = submit([run("set-1", R4, R5, R6, R7), sevens])

    assert response.status_code == 400
    assert response.json()["detail"] == "A tile appears more than once on the board."


def test_a_first_meld_under_30_points_is_400(store):
    store.docs[f"global_arena/{CHALLENGE_ID}"] = challenge(first_meld=True)
    small = [run("set-1", R4, R5, R6), {"id": "set-2", "type": "GROUP", "tiles": [B9, K9, Y9]}]

    response = submit(small)

    assert response.status_code == 400
    assert "at least 30 points" in response.json()["detail"]
    assert store.collection("arena_attempts") == {}


def test_a_first_meld_may_not_touch_the_table(store):
    store.docs[f"global_arena/{CHALLENGE_ID}"] = challenge(first_meld=True)

    response = submit(FOUR)

    assert response.status_code == 400
    assert "leave the sets on the table" in response.json()["detail"]


def test_an_unknown_challenge_is_404(store):
    response = submit(FOUR, challenge_id="sol_missing")

    assert response.status_code == 404
    assert response.json()["detail"] == "Challenge sol_missing not found."
    assert store.collection("arena_attempts") == {}


@pytest.mark.parametrize(
    "body",
    [
        {"board": FOUR},
        {"challenge_id": CHALLENGE_ID},
        {"challenge_id": "", "board": FOUR},
        {"challenge_id": CHALLENGE_ID, "board": [{"id": "s", "type": "RUN", "tiles": [tile("t", "PINK", 3)]}]},
        [1, 2],
    ],
)
def test_a_body_off_the_schema_is_422(store, body):
    assert client.post("/arena/submit", json=body).status_code == 422


def test_storage_down_is_503(monkeypatch):
    class Down:
        def get(self, path):
            raise StoreUnavailable("deadline exceeded")

    monkeypatch.setattr(score_store, "_store", Down())

    response = submit(FOUR)

    assert response.status_code == 503
    assert response.json()["detail"] == "Score storage is unavailable, try again."


def test_no_credentials_is_503(monkeypatch):
    def no_store():
        raise StoreUnavailable("no credentials")

    monkeypatch.setattr(score_store, "get_store", no_store)

    assert submit(FOUR).status_code == 503
