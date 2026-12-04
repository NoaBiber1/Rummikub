"""Solve every community challenge (`global_arena`) again with today's solver.

Challenges are published by the app with the score the solver gave at the time,
and nothing rescored them afterwards: a challenge from an older solver can say
"0 to match" for a position where 2 tiles fit, and one published while the live
backend ignored `first_meld` can hold a score no legal first meld reaches.

    pip install google-cloud-firestore    # once; not part of the backend image
    # Credentials: Application Default Credentials if set up, else the account
    # gcloud is signed in with (it needs access to the project).
    python tools/rescore_challenges.py                  # dry run: prints what would change
    python tools/rescore_challenges.py --apply          # writes the new scores
    python tools/rescore_challenges.py --apply --delete-empty   # also deletes 0-tile challenges

Runs with admin credentials, so the Firestore rules (which only let a score go
up) do not apply. Players' leaderboard totals and past attempts are left alone.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "project_rummikub_backend"))

from challenge_scoring import rescore_challenge  # noqa: E402

DEFAULT_PROJECT = "rummikub-solver-360e1"


def _firestore_client(project: str):
    """A Firestore client: Application Default Credentials, else gcloud's signed-in account."""
    import google.auth
    from google.auth.exceptions import DefaultCredentialsError
    from google.cloud import firestore

    try:
        credentials, _ = google.auth.default()
    except DefaultCredentialsError:
        from google.oauth2.credentials import Credentials

        gcloud = shutil.which("gcloud") or shutil.which("gcloud.cmd")
        if gcloud is None:
            raise SystemExit("No credentials: run `gcloud auth application-default login`.")
        token = subprocess.run(
            [gcloud, "auth", "print-access-token"], capture_output=True, text=True, check=True
        ).stdout.strip()
        credentials = Credentials(token)
    return firestore.Client(project=project, credentials=credentials)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", default=DEFAULT_PROJECT)
    parser.add_argument("--apply", action="store_true", help="write the changes (default: dry run)")
    parser.add_argument(
        "--delete-empty",
        action="store_true",
        help="with --apply, delete challenges where the algorithm places nothing (the app hides them)",
    )
    args = parser.parse_args()

    from google.cloud import firestore

    db = _firestore_client(args.project)

    changed = empty = failed = 0
    for snapshot in db.collection("global_arena").stream():
        data = snapshot.to_dict() or {}
        try:
            fields = rescore_challenge(data)
        except Exception as error:  # a malformed document: report it, go on
            failed += 1
            print(f"SKIP  {snapshot.id[:60]}: {error}")
            continue
        old = data.get("algorithm_score")
        new = fields["algorithm_score"]
        mark = "same" if old == new else "FIX "
        print(f"{mark}  {snapshot.id[:60]}: {old} -> {new}" + ("  (first meld)" if data.get("first_meld") else ""))
        if new == 0:
            empty += 1
            if args.apply and args.delete_empty:
                snapshot.reference.delete()
                print("      deleted: the algorithm places nothing")
                continue
        if old != new or data.get("algorithm_after_state") != fields["algorithm_after_state"]:
            changed += 1
            if args.apply:
                snapshot.reference.set({**fields, "rescored_at": firestore.SERVER_TIMESTAMP}, merge=True)

    verb = "updated" if args.apply else "would update"
    print(f"\n{verb} {changed}; {empty} place nothing; {failed} skipped.")
    if not args.apply:
        print("Dry run: nothing was written. Add --apply to write.")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
