"""Scores the server records: Arena attempts and recorded solves.

Each one is checked first and written in one transaction, so a rejected
attempt writes nothing and two requests cannot both credit the same points.
The leaderboard counts each position once per player: a replayed challenge
adds only a new best, and re-solving a position adds only what beats the
player's earlier solve of it. A position the player solved with Solve has
been seen, so playing it as a challenge is practice and counts nothing.
"""

from typing import Any, Optional

from challenge_scoring import (
    challenge_id as make_challenge_id,
    challenge_score,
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


class ChallengeNotFound(Exception):
    pass


def _json(model) -> Any:
    return model.model_dump(mode="json")


def _total(tx: Transaction, uid: str) -> int:
    return int((tx.get(f"users/{uid}") or {}).get("total_tiles_dropped", 0))


def _credit(tx: Transaction, uid: str, total: int, points: int) -> int:
    if points > 0:
        total += points
        tx.set(f"users/{uid}", {"total_tiles_dropped": total}, merge=True)
    return total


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
        previous_best = max((int(a.get("tiles_dropped", 0)) for a in attempts), default=0)
        total = _total(tx, uid)
        points = 0 if practice else max(0, placed - previous_best)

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
        total = _credit(tx, uid, total, points)
        return ArenaSubmitResponse(
            attempt_id=attempt_id,
            challenge_id=challenge_id,
            tiles_placed=placed,
            algorithm_score=algorithm_score,
            score=score,
            beat_algorithm=score > 0,
            previous_best=previous_best,
            points_added=points,
            total_tiles_dropped=total,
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
    """Save a solve to history, publish it as a challenge, and credit the leaderboard.

    What is saved is always the best move, ``moves[0]``; with no move the
    position is saved as it is, with 0 tiles placed. After a time-out the move
    may not be the best one, so it is saved with ``timed_out: true`` and is not
    published as the score to beat (``challenge_scoring.rescore_challenge``
    refuses a partial answer in the same way). A time-out that found no move
    saves nothing and returns None.
    """
    if timed_out and not moves:
        return None
    best = moves[0] if moves else None
    placed = best.tiles_used_from_rack if best else 0
    after = GameState(board=best.board, rack=best.remaining_rack) if best else before
    steps = best.solution_steps if best else []
    # A move that places nothing is not published: nothing to play.
    challenge = (
        make_challenge_id(before, first_meld=first_meld) if placed > 0 and not timed_out else None
    )
    position = make_position_id(before)

    def write(tx: Transaction) -> SolveRecord:
        existing = tx.get(f"global_arena/{challenge}") if challenge else None
        solver_best = int((tx.get(f"users/{uid}/positions/{position}") or {}).get("solver_best", 0))
        total = _total(tx, uid)
        points = max(0, placed - solver_best)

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
        total = _credit(tx, uid, total, points)
        return SolveRecord(
            history_id=history_id,
            challenge_id=challenge,
            points_added=points,
            total_tiles_dropped=total,
        )

    return store.run(write)
