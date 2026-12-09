"""Varied game states through ``/solve``: every move of every answer is checked.

The states are random but seeded, so the test always sees the same ones: small
and crowded boards, boards with jokers, large racks and first melds. For each
answer the test checks what the app relies on:

* the moves are numbered 1, 2, ... and ``moves_count`` is their number;
* they are in rank order: more rack tiles first, then a higher value sum;
* every move's board is legal and holds every tile that was on the board;
* every tile id of the state is in every move exactly once;
* the count and the value sum of a move match the tiles it plays;
* the solution steps of a move lead from the original board to its board;
* the request takes no longer than the agent's time limit plus a margin,
  and no answer is flagged as cut short by the time limit.

The answers are also compared with the agent called directly, to show that
``/solve`` returns all of the agent's moves, in the agent's order.
"""

import random
import time
from collections import Counter

from fastapi.testclient import TestClient

from conftest import AUTH
from main import app
from models import GameState, Set, SetType, SolutionStep, Tile, TileColor
from solver import AGENT_NO_MOVE, get_move
from test_solver_steps import replay
from validator import classify_tiles, validate_board, validate_opening

# The agent's own time limit. Importing ``main`` has put the agent's folders
# on Python's path, so this import has to come after it.
from rummikub_greedy import TIME_LIMIT_SECONDS  # noqa: E402

client = TestClient(app, headers=AUTH)

COLORS = (TileColor.RED, TileColor.YELLOW, TileColor.BLUE, TileColor.BLACK)
AGENT_COLOR = {TileColor.RED: "red", TileColor.YELLOW: "yellow", TileColor.BLUE: "blue", TileColor.BLACK: "black"}
JOKER_VALUE = 30
MAX_MOVES = 5
# A request may take the agent's limit plus a little for the conversion.
MAX_REQUEST_SECONDS = TIME_LIMIT_SECONDS + 0.5


def _random_set(rng: random.Random) -> list[tuple[TileColor, int]]:
    """A random legal set without jokers, as (color, value) pairs in board order."""
    if rng.random() < 0.4:
        value = rng.randint(1, 13)
        size = rng.choice([3, 4])
        return [(color, value) for color in rng.sample(COLORS, size)]
    length = rng.randint(3, 7)
    start = rng.randint(1, 13 - length + 1)
    color = rng.choice(COLORS)
    return [(color, value) for value in range(start, start + length)]


def _random_state(rng: random.Random, set_count: int, rack_size: int, joker_chance: float) -> GameState:
    """A legal board of ``set_count`` sets and a rack, drawn from one 106-tile set."""
    # What is left of the tile set: two copies of every tile and two jokers.
    left = Counter({(color, value): 2 for color in COLORS for value in range(1, 14)})
    left[(TileColor.JOKER, 0)] = 2
    made = 0  # number of tiles made so far, for their ids

    def take(color: TileColor, value: int) -> Tile:
        nonlocal made
        left[(color, value)] -= 1
        made += 1
        return Tile(id=f"t{made}", color=color, value=value)

    board = []
    for _ in range(40 * set_count):
        if len(board) == set_count:
            break
        wanted = _random_set(rng)
        # A joker may take the place of one or two of the tiles.
        for _ in range(2):
            if rng.random() < joker_chance:
                wanted[rng.randrange(len(wanted))] = (TileColor.JOKER, 0)
        enough_left = all(left[kind] >= count for kind, count in Counter(wanted).items())
        trial = [Tile(id="trial", color=color, value=value) for color, value in wanted]
        if not enough_left or classify_tiles(trial) == SetType.INVALID:
            continue
        tiles = [take(color, value) for color, value in wanted]
        board.append(Set(id=f"s{len(board)}", type=classify_tiles(tiles), tiles=tiles))

    rest = sorted(left.elements(), key=lambda kind: (kind[0].value, kind[1]))
    rng.shuffle(rest)
    rack = [take(color, value) for color, value in rest[:rack_size]]
    return GameState(board=board, rack=rack)


def _states() -> list[tuple[str, GameState, bool]]:
    """The seeded test states: (name, state, first_meld)."""
    rng = random.Random(20261207)
    states = []
    for number in range(30):
        state = _random_state(rng, rng.randint(0, 6), rng.randint(1, 14), joker_chance=0.1)
        states.append((f"ordinary {number}", state, False))
    for number in range(10):
        state = _random_state(rng, rng.randint(8, 14), rng.randint(8, 20), joker_chance=0.25)
        states.append((f"crowded {number}", state, False))
    for number in range(15):
        state = _random_state(rng, rng.randint(0, 6), rng.randint(6, 14), joker_chance=0.1)
        states.append((f"first meld {number}", state, True))
    return states


def _agent_tile(tile: Tile):
    return "J" if tile.color == TileColor.JOKER else (tile.value, AGENT_COLOR[tile.color])


def _check_answer(name: str, state: GameState, first_meld: bool, body: dict) -> int:
    """Check one ``/solve`` answer completely; return how many moves it has."""
    assert body["is_valid"] is True, name
    assert body["timed_out"] is False, name
    assert GameState(**body["original_state"]) == state, name

    moves = body["moves"]
    assert body["moves_count"] == len(moves) <= MAX_MOVES, name
    assert [move["id"] for move in moves] == list(range(1, len(moves) + 1)), name

    board_ids = [tile.id for rummikub_set in state.board for tile in rummikub_set.tiles]
    rack_ids = [tile.id for tile in state.rack]
    for move in moves:
        board = [Set(**rummikub_set) for rummikub_set in move["board"]]
        remaining = [Tile(**tile) for tile in move["remaining_rack"]]

        is_valid, message = validate_board(board)
        assert is_valid, f"{name}, move {move['id']}: {message}"

        # Every tile id of the state is in the move exactly once, and every
        # board tile is still on the board.
        new_board_ids = [tile.id for rummikub_set in board for tile in rummikub_set.tiles]
        remaining_ids = [tile.id for tile in remaining]
        assert Counter(new_board_ids + remaining_ids) == Counter(board_ids + rack_ids), name
        assert max(Counter(new_board_ids + remaining_ids).values()) == 1, name
        assert set(board_ids) <= set(new_board_ids), name
        # The tiles themselves are unchanged: same colour and value for each id.
        before = {tile.id: tile for rummikub_set in state.board for tile in rummikub_set.tiles}
        before.update({tile.id: tile for tile in state.rack})
        for tile in [tile for rummikub_set in board for tile in rummikub_set.tiles] + remaining:
            assert tile == before[tile.id], name
        # The remaining rack keeps the rack's order.
        assert remaining_ids == [tile_id for tile_id in rack_ids if tile_id in set(remaining_ids)], name

        played = [tile for tile in state.rack if tile.id not in set(remaining_ids)]
        assert move["tiles_used_from_rack"] == len(played) > 0, name
        assert move["value_sum"] == sum(
            JOKER_VALUE if tile.color == TileColor.JOKER else tile.value for tile in played
        ), name

        # The steps lead from the original board to this move's board.
        steps = [SolutionStep(**step) for step in move["solution_steps"]]
        assert replay(state.board, state.rack, steps) == {
            rummikub_set.id: {tile.id for tile in rummikub_set.tiles} for rummikub_set in board
        }, name

        if first_meld:
            assert board[: len(state.board)] == state.board, name
            is_valid, message = validate_opening(state.board, board)
            assert is_valid, f"{name}, move {move['id']}: {message}"

    # Rank order, and the same moves the agent gives when called directly.
    scores = [(move["tiles_used_from_rack"], move["value_sum"]) for move in moves]
    assert scores == sorted(scores, reverse=True), name
    hand = [_agent_tile(tile) for tile in state.rack]
    flat_board = [_agent_tile(tile) for rummikub_set in state.board for tile in rummikub_set.tiles]
    # Called without the table's sets: the moves must not depend on them.
    agent_answer, agent_timed_out = get_move(hand, flat_board, first_meld)
    assert agent_timed_out is False, name
    agent_moves = [] if agent_answer == AGENT_NO_MOVE else agent_answer
    assert scores == [(move.numOfTails, move.valueSum) for move in agent_moves], name
    for move, agent_move in zip(moves, agent_moves):
        remaining_kinds = [_agent_tile(Tile(**tile)) for tile in move["remaining_rack"]]
        assert remaining_kinds == agent_move.hand, name
    return len(moves)


def test_varied_states_give_legal_ranked_moves_within_the_time_limit():
    move_counts = []
    slowest = 0.0
    for name, state, first_meld in _states():
        payload = state.model_dump(mode="json")
        if first_meld:
            payload["first_meld"] = True

        start = time.perf_counter()
        response = client.post("/solve", json=payload)
        seconds = time.perf_counter() - start

        assert response.status_code == 200, f"{name}: {response.text}"
        body = response.json()
        assert seconds <= MAX_REQUEST_SECONDS, f"{name} took {seconds:.2f} s"
        assert body["execution_time_ms"] <= MAX_REQUEST_SECONDS * 1000, name
        slowest = max(slowest, seconds)
        move_counts.append(_check_answer(name, state, first_meld, body))

    # The states really are varied: some have no move, some one, some the full five.
    assert 0 in move_counts
    assert 1 in move_counts
    assert MAX_MOVES in move_counts
