"""Optional: recompute the leaderboard fields of every player from their Arena attempts.

The leaderboard ranks players by ``tiles_beating_algorithm``: the tiles they
placed in challenges where they beat the algorithm (SCRUM-141). Nothing needs
to be run after a deploy: the server fills these fields by itself for players
from before (``score_records.backfill_leaderboard`` at startup). This tool is
for checking them, or for recomputing them all, with the same rules
(``score_records.leaderboard_from_attempts``). Unlike the server, ``--apply``
also overwrites fields that are already set.

    pip install google-cloud-firestore    # once; not part of the backend image
    # Credentials: as for tools/rescore_challenges.py.
    python tools/recompute_leaderboard.py           # dry run: prints what it would write
    python tools/recompute_leaderboard.py --apply   # writes the fields

Only ``tiles_beating_algorithm``, ``challenges_beaten`` and
``challenges_matched`` are written on ``users/{uid}`` (merged, so nothing else
in the document changes); attempts, history and ``total_tiles_dropped`` are
only read. Players whose fields already hold these values are skipped.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "project_rummikub_backend"))

from rescore_challenges import DEFAULT_PROJECT, _firestore_client  # noqa: E402
from score_records import LEADERBOARD_FIELDS, leaderboard_from_attempts  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", default=DEFAULT_PROJECT)
    parser.add_argument("--apply", action="store_true", help="write the fields (default: dry run)")
    args = parser.parse_args()

    db = _firestore_client(args.project)
    attempts = [snapshot.to_dict() or {} for snapshot in db.collection("arena_attempts").stream()]
    players = leaderboard_from_attempts(attempts)

    changed = 0
    for uid, fields in sorted(players.items(), key=lambda item: -item[1]["tiles_beating_algorithm"]):
        user = db.document(f"users/{uid}")
        current = user.get().to_dict() or {}
        name = current.get("display_name", uid)
        if all(current.get(field) == fields[field] for field in LEADERBOARD_FIELDS):
            print(f"same  {name}: {fields}")
            continue
        changed += 1
        print(f"SET   {name}: {fields}  (old total_tiles_dropped: {current.get('total_tiles_dropped', 0)})")
        if args.apply:
            user.set(fields, merge=True)

    verb = "updated" if args.apply else "would update"
    print(f"\n{len(attempts)} attempts by {len(players)} players; {verb} {changed}.")
    if not args.apply:
        print("Dry run: nothing was written. Add --apply to write.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
