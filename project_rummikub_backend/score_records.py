"""Scores the server records: Arena attempts and recorded solves.

Each one is checked first and written in one transaction, so a rejected
attempt writes nothing and two requests cannot both credit the same points.
The leaderboard (``users.tiles_beating_algorithm``) counts only Arena wins:
an attempt that places more tiles than the algorithm adds all the tiles it
placed. Each challenge counts once per player, by their best win, so a replay
adds only what beats it. Solve adds nothing. A position the player solved
with Solve has been seen, so playing it as a challenge is practice and counts
nothing. ``challenges_beaten`` and ``challenges_matched`` count each challenge
once, by the player's best result on it. These fields are only ever added to
a user's document; ``total_tiles_dropped`` (the old leaderboard) is left as
it was.

Players who played before these fields existed get them filled from their
past attempts, by the server itself: on their next attempt
(``submit_arena_attempt``), and for everyone once after a deploy
(``backfill_leaderboard``, run by ``main.py`` at startup).
"""

from typing import Any, Optional

from challenge_scoring import (
    BEATEN,
    MATCHED,
    challenge_id as make_challenge_id,
    challenge_score,
    challenge_standing,
    count_placed_rack_tiles,
    position_fingerprint,
    position_id as make_position_id,
    solver_challenge_title,
)
from models import (
    ArenaSubmitResponse,
    GameState,
    Move,
    Set,
    SolveRecord,
)
from score_store import NOW, ScoreStore, Transaction


def leaderboard_from_attempts(attempts: list[dict]) -> dict[str, dict[str, int]]:
    """Every player's leaderboard fields, computed from all their ``arena_attempts``.

    The same rules as ``submit_arena_attempt`` applies one attempt at a time;
    ``tools/recompute_leaderboard.py`` uses it to fill the fields for players
    who played before they existed.
    """
    by_challenge: dict[tuple[str, str], list[dict]] = {}
    for attempt in attempts:
        if attempt.get("user_id") and attempt.get("challenge_id"):
            by_challenge.setdefault((attempt["user_id"], attempt["challenge_id"]), []).append(attempt)
    players: dict[str, dict[str, int]] = {}
    for (uid, _), challenge_attempts in by_challenge.items():
        best_win, result = challenge_standing(challenge_attempts)
        beaten, matched = _result_counts(result)
        fields = players.setdefault(uid, dict.fromkeys(LEADERBOARD_FIELDS, 0))
        fields["tiles_beating_algorithm"] += best_win
        fields["challenges_beaten"] += beaten
        fields["challenges_matched"] += matched
    return players


class ChallengeNotFound(Exception):
    pass


def _json(model) -> Any:
    return model.model_dump(mode="json")


# The leaderboard fields of ``users/{uid}``, all written by the server only.
LEADERBOARD_FIELDS = ("tiles_beating_algorithm", "challenges_beaten", "challenges_matched")


def _leaderboard(tx: Transaction, uid: str) -> tuple[dict[str, int], bool]:
    """The player's leaderboard fields, and whether their document already has them.

    A player from before the fields existed gets them computed from all their
    past attempts, so their earlier wins still count.
    """
    user = tx.get(f"users/{uid}") or {}
    if LEADERBOARD_FIELDS[0] in user:
        return {field: int(user.get(field, 0)) for field in LEADERBOARD_FIELDS}, True
    past = leaderboard_from_attempts(tx.find("arena_attempts", user_id=uid))
    return past.get(uid, dict.fromkeys(LEADERBOARD_FIELDS, 0)), False


# Set once every player from before SCRUM-141 has their leaderboard fields.
BACKFILL_MARKER = "meta/leaderboard_backfill"


def backfill_leaderboard(store: ScoreStore) -> int:
    """Give every player who has Arena attempts but no leaderboard fields their fields.

    Safe to run any number of times, also from several server instances at
    once: each player is filled in their own transaction, and only while
    their document still has no ``tiles_beating_algorithm``, so a live
    attempt is never overwritten. Only the three leaderboard fields are
    written (merged); nothing is changed or deleted. Returns how many players
    were filled; does nothing once ``BACKFILL_MARKER`` exists.
    """
    if store.get(BACKFILL_MARKER) is not None:
        return 0
    attempts = store.run(lambda tx: tx.find("arena_attempts"))
    players = sorted({a["user_id"] for a in attempts if a.get("user_id")})

    def fill(uid: str):
        def write(tx: Transaction) -> bool:
            fields, present = _leaderboard(tx, uid)
            if present:
                return False
            tx.set(f"users/{uid}", fields, merge=True)
            return True

        return write

    filled = sum(store.run(fill(uid)) for uid in players)
    store.run(lambda tx: tx.set(BACKFILL_MARKER, {"done_at": NOW}))
    return filled


def _result_counts(result: int) -> tuple[int, int]:
    """``(challenges_beaten, challenges_matched)`` that one challenge's result adds."""
    return int(result == BEATEN), int(result == MATCHED)


def submit_arena_attempt(
    store: ScoreStore, uid: str, challenge_id: str, board: list[Set]
) -> ArenaSubmitResponse:
    """Score and record one attempt. Raises ``ChallengeNotFound``, or ``ValueError`` for an illegal board."""
    challenge = store.get(f"global_arena/{challenge_id}")
    if challenge is None:
        raise ChallengeNotFound(f"Challenge {challenge_id} not found.")
    # The starting position comes from Firestore, never from the app.
    initial = GameState.model_validate(challenge["initial_state"])
    first_meld = challenge.get("first_meld") is True
    algorithm_score = int(challenge.get("algorithm_score", 0))
    algorithm_after = challenge.get("algorithm_after_state")

    placed = count_placed_rack_tiles(initial, board, first_meld=first_meld)
    on_board = {tile.id for s in board for tile in s.tiles}
    after = GameState(board=board, rack=[t for t in initial.rack if t.id not in on_board])
    score = challenge_score(placed, algorithm_score)
    position = make_position_id(initial)

    def write(tx: Transaction) -> ArenaSubmitResponse:
        practice = tx.get(f"users/{uid}/positions/{position}") is not None
        attempts = tx.find("arena_attempts", user_id=uid, challenge_id=challenge_id)
        attempt = {"tiles_dropped": placed, "algorithm_score": algorithm_score, "practice": practice}
        previous_win, previous_result = challenge_standing(attempts)
        best_win, result = challenge_standing([*attempts, attempt])
        points = best_win - previous_win
        leaderboard, present = _leaderboard(tx, uid)

        attempt_id = tx.new_id("arena_attempts")
        tx.set(
            f"arena_attempts/{attempt_id}",
            {
                "challenge_id": challenge_id,
                "user_id": uid,
                "timestamp": NOW,
                "tiles_dropped": placed,
                "algorithm_score": algorithm_score,
                "beat_algorithm": placed > algorithm_score,
                "matched_algorithm": placed >= algorithm_score,
                "practice": practice,
                "before_state": _json(initial),
                "after_state": _json(after),
            },
        )
        history_id = tx.new_id("games_history")
        tx.set(
            f"games_history/{history_id}",
            {
                "user_id": uid,
                "timestamp": NOW,
                "tiles_dropped": placed,
                "before_state": _json(initial),
                "after_state": _json(after),
                "source": "arena",
                "challenge_id": challenge_id,
                "algorithm_score": algorithm_score,
                **({"algorithm_after_state": algorithm_after} if algorithm_after else {}),
                **({"first_meld": True} if first_meld else {}),
            },
        )
        changed = (points, result) != (0, previous_result)
        if changed or (not present and any(leaderboard.values())):
            if changed:
                beaten, matched = _result_counts(result)
                was_beaten, was_matched = _result_counts(previous_result)
                leaderboard["tiles_beating_algorithm"] += points
                leaderboard["challenges_beaten"] += beaten - was_beaten
                leaderboard["challenges_matched"] += matched - was_matched
            tx.set(f"users/{uid}", leaderboard, merge=True)
        return ArenaSubmitResponse(
            attempt_id=attempt_id,
            challenge_id=challenge_id,
            tiles_placed=placed,
            algorithm_score=algorithm_score,
            score=score,
            beat_algorithm=score > 0,
            previous_best=previous_win,
            points_added=points,
            tiles_beating_algorithm=leaderboard["tiles_beating_algorithm"],
            practice=practice,
        )

    return store.run(write)


def record_solve(
    store: ScoreStore,
    uid: str,
    before: GameState,
    moves: list[Move],
    timed_out: bool = False,
    first_meld: bool = False,
) -> Optional[SolveRecord]:
    """Save a solve to history and publish it as a challenge. The leaderboard is not credited.

    What is saved is always the best move, ``moves[0]``; with no move the
    position is saved as it is, with 0 tiles placed. After a time-out the best
    move that was found is saved and published exactly like any other; only
    its history entry has ``timed_out: true``. A time-out that found no move
    saves nothing and returns None.
    """
    if timed_out and not moves:
        return None
    best = moves[0] if moves else None
    placed = best.tiles_used_from_rack if best else 0
    after = GameState(board=best.board, rack=best.remaining_rack) if best else before
    steps = best.solution_steps if best else []
    # A move that places nothing is not published: nothing to play.
    challenge = make_challenge_id(before, first_meld=first_meld) if placed > 0 else None
    position = make_position_id(before)

    def write(tx: Transaction) -> SolveRecord:
        existing = tx.get(f"global_arena/{challenge}") if challenge else None
        solver_best = int((tx.get(f"users/{uid}/positions/{position}") or {}).get("solver_best", 0))

        history_id = tx.new_id("games_history")
        tx.set(
            f"games_history/{history_id}",
            {
                "user_id": uid,
                "timestamp": NOW,
                "tiles_dropped": placed,
                "before_state": _json(before),
                "after_state": _json(after),
                "source": "solver",
                **({"first_meld": True} if first_meld else {}),
                **({"timed_out": True} if timed_out else {}),
                **({"solution_steps": [_json(step) for step in steps]} if steps else {}),
            },
        )
        if challenge:
            previous_score = int((existing or {}).get("algorithm_score", -1))
            # A better solution is already published: keep it, with the position
            # as it was stored (its tile ids are the ones its solution uses).
            if not (previous_score > placed and (existing or {}).get("algorithm_after_state")):
                tx.set(
                    f"global_arena/{challenge}",
                    {
                        "title": solver_challenge_title(before, placed),
                        "initial_state": _json(before),
                        "algorithm_score": placed,
                        "algorithm_after_state": _json(after),
                        "source": "solver",
                        **({"first_meld": True} if first_meld else {}),
                        "fingerprint": position_fingerprint(before),
                        "updated_at": NOW,
                        **({} if existing else {"created_at": NOW}),
                    },
                    merge=True,
                )
        # Also marks the position as seen: playing it as a challenge afterwards
        # is practice, since the player has seen the algorithm's answer.
        tx.set(
            f"users/{uid}/positions/{position}",
            {"solver_best": max(placed, solver_best), "updated_at": NOW},
            merge=True,
        )
        return SolveRecord(history_id=history_id, challenge_id=challenge)

    return store.run(write)
