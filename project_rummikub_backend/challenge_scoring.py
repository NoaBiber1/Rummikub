"""Scoring for community challenges, as pure functions.

Challenges and the leaderboard live in Firestore; nothing here touches storage
(``tools/rescore_challenges.py`` writes what ``rescore_challenge`` returns).
"""

from models import GameState, Set
from solver import solve_rummikub
from validator import validate_board, validate_opening


def count_placed_rack_tiles(
    initial: GameState, final_board: list[Set], first_meld: bool = False
) -> int:
    """Check a submitted board is a legal result for ``initial``; return how many rack tiles it places.

    Every tile that started on the board must still be on it, and every other tile must come
    from the rack, unchanged. With ``first_meld`` the 30-point opening rule applies. Raises ``ValueError`` with the reason otherwise.
    """
    is_valid, error_message = validate_board(final_board)
    if not is_valid:
        raise ValueError(error_message)
    final_tiles = [tile for s in final_board for tile in s.tiles]
    if len({tile.id for tile in final_tiles}) != len(final_tiles):
        raise ValueError("A tile appears more than once on the board.")

    board_tiles = {tile.id: tile for s in initial.board for tile in s.tiles}
    rack_tiles = {tile.id: tile for tile in initial.rack}
    final_by_id = {tile.id: tile for tile in final_tiles}
    if board_tiles.keys() - final_by_id.keys():
        raise ValueError("Tiles that were on the board cannot be removed.")
    placed = 0
    for tile_id, tile in final_by_id.items():
        original = board_tiles.get(tile_id) or rack_tiles.get(tile_id)
        if original is None or (original.color, original.value) != (tile.color, tile.value):
            raise ValueError(f"Tile {tile_id} is not part of this challenge.")
        if tile_id in rack_tiles:
            placed += 1
    if first_meld:
        is_valid, error_message = validate_opening(initial.board, final_board)
        if not is_valid:
            raise ValueError(error_message)
    return placed


def challenge_score(human_placed: int, ai_placed: int) -> int:
    """``human_placed - ai_placed``: positive beats the algorithm, 0 ties it."""
    return human_placed - ai_placed


# A player's result on one challenge, from worst to best.
NO_RESULT, MATCHED, BEATEN = 0, 1, 2


def challenge_standing(attempts: list[dict]) -> tuple[int, int]:
    """A player's ``(best_win, result)`` on one challenge, from their ``arena_attempts``.

    ``best_win`` is the most tiles placed in an attempt that beat the algorithm
    (0 without a win): what the challenge adds to the leaderboard. ``result``
    is ``BEATEN``, ``MATCHED`` (placed as many tiles as the algorithm) or
    ``NO_RESULT``. Practice attempts count nothing. Each attempt is judged
    against the algorithm score it was played against.
    """
    best_win = 0
    result = NO_RESULT
    for attempt in attempts:
        if attempt.get("practice") is True or "algorithm_score" not in attempt:
            continue
        placed = int(attempt.get("tiles_dropped", 0))
        target = int(attempt["algorithm_score"])
        if placed > target:
            best_win = max(best_win, placed)
            result = BEATEN
        elif placed == target and placed > 0:
            result = max(result, MATCHED)
    return best_win, result


def position_fingerprint(state: GameState) -> str:
    """The app's ``GameStateFingerprint.canonical``: the position without tile or set ids."""

    def key(tile) -> str:
        return f"{tile.color.value}:{tile.value}"

    sets = sorted(",".join(key(t) for t in s.tiles) for s in state.board)
    rack = sorted(key(t) for t in state.rack)
    return "|".join(sets) + "||" + ",".join(rack)


# One letter per color for long challenge ids; BLUE and BLACK share a first letter.
_LETTERS = {"RED": "R", "BLUE": "U", "BLACK": "K", "YELLOW": "Y", "JOKER": "J"}


def _compact_fingerprint(state: GameState) -> str:
    def tile(t) -> str:
        return f"{_LETTERS.get(t.color.value, t.color.value)}{t.value}"

    sets = sorted(",".join(tile(t) for t in s.tiles) for s in state.board)
    rack = sorted(tile(t) for t in state.rack)
    return "|".join(sets) + "||" + ",".join(rack)


def challenge_id(state: GameState, first_meld: bool = False) -> str:
    """The app's ``GameStateFingerprint.challengeId``: the ``global_arena`` document id.

    Must give the same id as the Dart code (shared cases in
    ``tests/fixtures/fingerprint_cases.json``), so a position published by an
    older app build and by the server is one challenge.
    """
    prefix = "open" if first_meld else "sol"
    raw = position_fingerprint(state)
    if len(raw) <= 700:
        return f"{prefix}_{raw}"
    return f"{prefix}_c_{_compact_fingerprint(state)}"


def position_id(state: GameState) -> str:
    """The app's ``GameStateFingerprint.positionId``: ``users/{uid}/positions`` document id."""
    return challenge_id(state)


def solver_challenge_title(state: GameState, placed: int) -> str:
    """The app's ``_solverChallengeTitle``."""
    return f"Solver: {len(state.board)} sets, {len(state.rack)} rack → {placed}"


def rescore_challenge(data: dict) -> dict:
    """Solve a stored ``global_arena`` challenge again with today's solver.

    Returns the fields to write: ``algorithm_score``, ``algorithm_after_state`` (the same
    ``{board, rack}`` JSON the app stores), ``title`` and ``fingerprint``. Challenges published
    by an older solver, or by an app whose backend ignored ``first_meld``, can hold a score no
    legal move reaches, or miss moves; this replaces it with the exact one.

    Raises ``RuntimeError`` if the solver ran out of time, because its answer
    is then not known to be the best move.
    """
    initial = GameState.model_validate(data["initial_state"])
    first_meld = data.get("first_meld") is True
    moves, timed_out = solve_rummikub(initial, first_meld=first_meld)
    if timed_out:
        # A partial answer may score too low, so it is never stored as the
        # algorithm's score. The rescoring tool reports the challenge as skipped.
        raise RuntimeError("the solver ran out of time on this challenge; run it again")
    if moves:
        # The challenge is scored against the best move, which is the first one.
        best_move = moves[0]
        after = GameState(board=best_move.board, rack=best_move.remaining_rack)
        placed = best_move.tiles_used_from_rack
    else:
        # No tile can be played: the position stays as it is.
        after = initial
        placed = 0
    return {
        "algorithm_score": placed,
        "algorithm_after_state": after.model_dump(mode="json"),
        "title": solver_challenge_title(initial, placed),
        "fingerprint": position_fingerprint(initial),
    }
