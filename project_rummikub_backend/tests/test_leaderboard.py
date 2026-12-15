"""The leaderboard rules: only wins over the algorithm count (SCRUM-141)."""

from challenge_scoring import BEATEN, MATCHED, NO_RESULT, challenge_standing
from score_records import leaderboard_from_attempts


def attempt(placed, target, practice=False, user="u1", challenge="c1"):
    return {
        "user_id": user,
        "challenge_id": challenge,
        "tiles_dropped": placed,
        "algorithm_score": target,
        "practice": practice,
    }


def test_a_win_counts_all_the_tiles_placed():
    assert challenge_standing([attempt(7, 5)]) == (7, BEATEN)


def test_a_tie_is_a_match_and_scores_nothing():
    assert challenge_standing([attempt(5, 5)]) == (0, MATCHED)


def test_a_loss_scores_nothing():
    assert challenge_standing([attempt(3, 5)]) == (0, NO_RESULT)
    assert challenge_standing([]) == (0, NO_RESULT)


def test_the_best_win_and_the_best_result_count():
    assert challenge_standing([attempt(5, 5), attempt(6, 5), attempt(9, 5), attempt(2, 5)]) == (9, BEATEN)


def test_practice_counts_nothing():
    assert challenge_standing([attempt(9, 5, practice=True)]) == (0, NO_RESULT)


def test_each_attempt_is_judged_against_its_own_algorithm_score():
    # The challenge was rescored from 3 to 6 between the two attempts.
    assert challenge_standing([attempt(4, 3), attempt(5, 6)]) == (4, BEATEN)


def test_an_attempt_without_an_algorithm_score_is_skipped():
    assert challenge_standing([{"tiles_dropped": 4}]) == (0, NO_RESULT)


def test_leaderboard_from_attempts_adds_up_each_players_challenges():
    attempts = [
        attempt(4, 3, challenge="a"),
        attempt(6, 3, challenge="a"),
        attempt(2, 1, challenge="b"),
        attempt(3, 3, challenge="c"),
        attempt(1, 3, challenge="d"),
        attempt(5, 3, challenge="e", practice=True),
        attempt(3, 3, user="u2", challenge="a"),
    ]

    assert leaderboard_from_attempts(attempts) == {
        "u1": {"tiles_beating_algorithm": 8, "challenges_beaten": 2, "challenges_matched": 1},
        "u2": {"tiles_beating_algorithm": 0, "challenges_beaten": 0, "challenges_matched": 1},
    }


# The automatic fill for players from before SCRUM-141.

from memory_store import MemoryStore  # noqa: E402
from score_records import BACKFILL_MARKER, backfill_leaderboard  # noqa: E402


def old_store():
    return MemoryStore(
        {
            "users/old": {"display_name": "Old", "total_tiles_dropped": 30},
            "users/done": {"display_name": "Done", "tiles_beating_algorithm": 9, "challenges_beaten": 1},
            "arena_attempts/a1": attempt(5, 3, user="old", challenge="a"),
            "arena_attempts/a2": attempt(3, 3, user="old", challenge="b"),
            "arena_attempts/a3": attempt(7, 3, user="done", challenge="a"),
            "arena_attempts/a4": attempt(4, 3, user="nodoc", challenge="a"),
        }
    )


def test_backfill_adds_only_the_new_fields_to_players_without_them():
    store = old_store()

    assert backfill_leaderboard(store) == 2

    assert store.get("users/old") == {
        "display_name": "Old",
        "total_tiles_dropped": 30,
        "tiles_beating_algorithm": 5,
        "challenges_beaten": 1,
        "challenges_matched": 1,
    }
    # Already filled (by the server, after a live attempt): left alone.
    assert store.get("users/done") == {"display_name": "Done", "tiles_beating_algorithm": 9, "challenges_beaten": 1}
    assert store.get("users/nodoc")["tiles_beating_algorithm"] == 4
    assert store.get(BACKFILL_MARKER) is not None


def test_backfill_runs_once():
    store = old_store()
    backfill_leaderboard(store)
    store.docs["users/old"]["tiles_beating_algorithm"] = 99
    before = dict(store.docs)

    assert backfill_leaderboard(store) == 0
    assert store.docs == before


def test_backfill_is_safe_to_repeat_before_the_marker():
    store = old_store()
    backfill_leaderboard(store)
    del store.docs[BACKFILL_MARKER]
    filled = {path: dict(doc) for path, doc in store.docs.items() if path.startswith("users/")}

    assert backfill_leaderboard(store) == 0
    assert {path: doc for path, doc in store.docs.items() if path.startswith("users/")} == filled
