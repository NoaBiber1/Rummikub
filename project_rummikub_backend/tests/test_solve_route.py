from collections import Counter

from fastapi.testclient import TestClient

from conftest import AUTH
from main import app
from models import GameState, Set
from validator import validate_board

# The agent's own time limit. Importing ``main`` has put the agent's folders
# on Python's path, so this import has to come after it.
from rummikub_greedy import TIME_LIMIT_SECONDS  # noqa: E402

client = TestClient(app, headers=AUTH)
# A request may take the agent's limit plus a little for the conversion.
MAX_REQUEST_MS = int(TIME_LIMIT_SECONDS * 1000) + 500


def _tile(tile_id: str, color: str, value: int) -> dict:
    return {"id": tile_id, "color": color, "value": value}


def _payload(board: list[dict], rack: list[dict]) -> dict:
    return {"board": board, "rack": rack}


def test_solve_returns_ranked_moves_with_legal_boards():
    payload = _payload(
        board=[{
            "id": "reds",
            "type": "RUN",
            "tiles": [_tile("r7", "RED", 7), _tile("r8", "RED", 8), _tile("r9", "RED", 9)],
        }],
        rack=[_tile("r10", "RED", 10), _tile("j1", "JOKER", 0), _tile("y2", "YELLOW", 2)],
    )

    response = client.post("/solve", json=payload)

    assert response.status_code == 200
    body = response.json()
    assert body["is_valid"] is True
    assert body["original_state"] == payload
    assert 0 <= body["execution_time_ms"] <= MAX_REQUEST_MS
    assert set(body) == {
        "original_state", "moves", "moves_count", "timed_out", "is_valid", "execution_time_ms", "record",
    }
    assert body["timed_out"] is False

    # Three moves: the red 10 with the joker, the joker alone, the red 10 alone.
    moves = body["moves"]
    assert body["moves_count"] == len(moves) == 3
    assert [move["id"] for move in moves] == [1, 2, 3]
    assert [(move["tiles_used_from_rack"], move["value_sum"]) for move in moves] == [(2, 40), (1, 30), (1, 10)]
    assert [[tile["id"] for tile in move["remaining_rack"]] for move in moves] == [
        ["y2"],
        ["r10", "y2"],
        ["j1", "y2"],
    ]
    for move in moves:
        assert set(move) == {
            "id", "tiles_used_from_rack", "value_sum", "board", "remaining_rack", "solution_steps",
        }
        board = [Set(**rummikub_set) for rummikub_set in move["board"]]
        assert validate_board(board)[0]
        assert move["solution_steps"]
    best_board_ids = Counter(tile["id"] for rummikub_set in moves[0]["board"] for tile in rummikub_set["tiles"])
    assert best_board_ids == Counter(["r7", "r8", "r9", "r10", "j1"])


def test_invalid_board_is_rejected_with_400():
    payload = _payload(
        board=[{
            "id": "bad",
            "type": "GROUP",
            "tiles": [_tile("r5", "RED", 5), _tile("r5b", "RED", 5), _tile("b5", "BLUE", 5)],
        }],
        rack=[],
    )

    response = client.post("/solve", json=payload)

    assert response.status_code == 400
    assert "Set 1 is" in response.json()["detail"]
    assert "bad" not in response.json()["detail"]


def test_repeated_tile_id_is_rejected_with_400():
    payload = _payload(
        board=[{
            "id": "fours",
            "type": "GROUP",
            "tiles": [_tile("x", "RED", 4), _tile("b4", "BLUE", 4), _tile("k4", "BLACK", 4)],
        }],
        rack=[_tile("x", "YELLOW", 4)],
    )

    response = client.post("/solve", json=payload)

    assert response.status_code == 400
    assert "appears more than once" in response.json()["detail"]


def test_third_copy_of_a_tile_is_rejected_with_400():
    payload = _payload(
        board=[{
            "id": "reds",
            "type": "RUN",
            "tiles": [_tile("r4", "RED", 4), _tile("r5a", "RED", 5), _tile("r6", "RED", 6)],
        }],
        rack=[_tile("r5b", "RED", 5), _tile("r5c", "RED", 5)],
    )

    response = client.post("/solve", json=payload)

    assert response.status_code == 400
    assert "3 copies of RED 5" in response.json()["detail"]


def test_out_of_range_tile_value_is_rejected_by_the_schema():
    response = client.post("/solve", json=_payload(board=[], rack=[_tile("r14", "RED", 14)]))

    assert response.status_code == 422


def test_empty_rack_returns_no_moves():
    board = [{
        "id": "fives",
        "type": "GROUP",
        "tiles": [_tile("r5", "RED", 5), _tile("b5", "BLUE", 5), _tile("k5", "BLACK", 5)],
    }]

    response = client.post("/solve", json=_payload(board=board, rack=[]))

    assert response.status_code == 200
    assert response.json()["moves"] == []
    assert response.json()["moves_count"] == 0
    assert response.json()["timed_out"] is False
    assert response.json()["is_valid"] is True
    assert GameState(**response.json()["original_state"]) == GameState(board=board, rack=[])


def test_first_meld_applies_the_opening_rule_and_is_not_echoed():
    payload = _payload(
        board=[],
        rack=[_tile("r8", "RED", 8), _tile("r9", "RED", 9), _tile("r10", "RED", 10)],
    )

    normal = client.post("/solve", json=payload).json()
    opening = client.post("/solve", json={**payload, "first_meld": True}).json()

    assert normal["moves"][0]["tiles_used_from_rack"] == 3
    # 8 + 9 + 10 is under 30 points: no move for a first meld.
    assert opening["moves"] == []
    assert opening["moves_count"] == 0
    assert opening["timed_out"] is False
    assert opening["original_state"] == payload


def test_time_out_is_flagged_and_differs_from_no_move(monkeypatch):
    import rummikub_greedy

    board = [{
        "id": "reds",
        "type": "RUN",
        "tiles": [_tile("r7", "RED", 7), _tile("r8", "RED", 8), _tile("r9", "RED", 9)],
    }]
    playable = _payload(board=board, rack=[_tile("r10", "RED", 10)])
    not_playable = _payload(board=board, rack=[_tile("b2", "BLUE", 2)])

    # The search finished and found nothing: there is no move.
    no_move = client.post("/solve", json=not_playable).json()
    assert (no_move["moves"], no_move["moves_count"], no_move["timed_out"]) == ([], 0, False)

    # The search finished and found the move.
    in_time = client.post("/solve", json=playable).json()
    assert (in_time["moves_count"], in_time["timed_out"]) == (1, False)

    # The agent's whole limit is its reserve, so the search gets no time at all.
    monkeypatch.setattr(rummikub_greedy, "TIME_LIMIT_SECONDS", rummikub_greedy.RESERVED_SECONDS)
    response = client.post("/solve", json=playable)

    assert response.status_code == 200
    out_of_time = response.json()
    assert out_of_time["moves"] == []
    assert out_of_time["moves_count"] == 0
    assert out_of_time["timed_out"] is True
    assert out_of_time["is_valid"] is True
    assert out_of_time["original_state"] == playable
