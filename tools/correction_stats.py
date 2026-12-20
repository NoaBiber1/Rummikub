r"""Recognition-correction metrics from the ``vision_corrections`` collection (SCRUM-143).

The course spec's evaluation metric "recognition correction ability (accuracy
after correction, average correction time)". On every Solve after a photo the
app writes one document to ``vision_corrections``
(``FirebaseService.saveVisionCorrection``): the recognized state, the state the
user solved after correcting it, and the correction stats of
``GameProvider.correctionStats``. This tool only reads them.

    pip install google-cloud-firestore    # once; not part of the backend image
    # Credentials: a service-account key (Firebase console > Project settings >
    # Service accounts; keep it out of the repository), or gcloud's
    # application-default login:
    $env:GOOGLE_APPLICATION_CREDENTIALS = "$HOME\Downloads\<key>.json"
    python tools/correction_stats.py --since 2026-12-21
    python tools/correction_stats.py --since 2026-12-21 --per-record
    python tools/correction_stats.py --from-file export.json   # offline, no Firestore

It never writes: there is no apply mode. Printed:

- records: documents from ``--since`` on (all documents without it)
- correction time: mean and median of ``duration_ms`` (from recognition to Solve), in seconds
- edits per photo pair: mean ``edit_count``, and the total per kind of edit
- recognition accuracy before correction: 1 - sum(tiles_changed) / sum(tiles_detected)
- no correction needed: share of records with ``tiles_changed == 0``
- accuracy after correction: share of ``user_corrected_output`` states that pass
  ``validate_board`` and ``validate_tile_counts`` (the backend's validator)

Records written before the app stored stats (no ``duration_ms``) count in the
record total and in accuracy after correction, but not in the time, edit and
before-correction figures; the output says how many there were.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from dataclasses import dataclass, field
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any, Iterable

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "project_rummikub_backend"))

from pydantic import ValidationError  # noqa: E402

from models import GameState  # noqa: E402
from validator import validate_board, validate_tile_counts  # noqa: E402

COLLECTION = "vision_corrections"
DEFAULT_PROJECT = "rummikub-solver-360e1"


def corrected_state_valid(record: dict[str, Any]) -> tuple[bool, str]:
    """Whether the state the user solved passes the backend's validator."""
    raw = record.get("user_corrected_output")
    if not isinstance(raw, dict):
        return False, "no user_corrected_output"
    try:
        state = GameState.model_validate(raw)
    except ValidationError as error:
        return False, f"not a game state: {error.errors()[0]['msg']}"
    ok, message = validate_board(state.board)
    if not ok:
        return False, message
    return validate_tile_counts(state)


def _has_stats(record: dict[str, Any]) -> bool:
    return record.get("duration_ms") is not None


@dataclass
class Summary:
    records: int = 0
    with_stats: int = 0
    mean_seconds: float | None = None
    median_seconds: float | None = None
    mean_edits: float | None = None
    edits_by_kind: dict[str, int] = field(default_factory=dict)
    tiles_detected: int = 0
    tiles_changed: int = 0
    accuracy_before: float | None = None
    no_correction_share: float | None = None
    valid_after: int = 0
    accuracy_after: float | None = None
    invalid: list[tuple[str, str]] = field(default_factory=list)


def summarize(records: Iterable[tuple[str, dict[str, Any]]]) -> Summary:
    """The metrics of ``(document id, document)`` pairs."""
    summary = Summary()
    seconds: list[float] = []
    edits: list[int] = []
    kinds: Counter[str] = Counter()
    no_correction = 0
    for doc_id, record in records:
        summary.records += 1
        ok, message = corrected_state_valid(record)
        if ok:
            summary.valid_after += 1
        else:
            summary.invalid.append((doc_id, message))
        if not _has_stats(record):
            continue
        summary.with_stats += 1
        seconds.append(record["duration_ms"] / 1000)
        record_edits = record.get("edits") or {}
        kinds.update({kind: int(count) for kind, count in record_edits.items()})
        edits.append(int(record.get("edit_count", sum(record_edits.values()))))
        changed = int(record.get("tiles_changed", 0))
        summary.tiles_detected += int(record.get("tiles_detected", 0))
        summary.tiles_changed += changed
        no_correction += changed == 0

    if summary.records:
        summary.accuracy_after = summary.valid_after / summary.records
    if seconds:
        summary.mean_seconds = statistics.fmean(seconds)
        summary.median_seconds = statistics.median(seconds)
        summary.mean_edits = statistics.fmean(edits)
        summary.no_correction_share = no_correction / summary.with_stats
        summary.edits_by_kind = dict(kinds.most_common())
    if summary.tiles_detected:
        summary.accuracy_before = 1 - summary.tiles_changed / summary.tiles_detected
    return summary


def _timestamp(record: dict[str, Any]) -> datetime | None:
    value = record.get("timestamp")
    if isinstance(value, datetime):
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
    if isinstance(value, str):
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
    return None


def since_filter(
    records: Iterable[tuple[str, dict[str, Any]]], since: date | None
) -> list[tuple[str, dict[str, Any]]]:
    """Records from ``since`` (00:00 UTC) on. Without a timestamp a record is
    left out when ``since`` is given: it cannot be shown to be new."""
    if since is None:
        return list(records)
    start = datetime(since.year, since.month, since.day, tzinfo=timezone.utc)
    kept = []
    for doc_id, record in records:
        stamp = _timestamp(record)
        if stamp is not None and stamp >= start:
            kept.append((doc_id, record))
    return kept


def _pct(value: float | None) -> str:
    return "-" if value is None else f"{value:.1%}"


def _num(value: float | None, unit: str = "") -> str:
    return "-" if value is None else f"{value:.1f}{unit}"


def report(summary: Summary, since: date | None) -> str:
    lines = [
        f"vision_corrections{f' since {since.isoformat()}' if since else ''}",
        f"  records:                               {summary.records}"
        f"  ({summary.with_stats} with correction stats)",
        f"  correction time, mean / median:        {_num(summary.mean_seconds, ' s')}"
        f" / {_num(summary.median_seconds, ' s')}",
        f"  edits per photo pair (mean):           {_num(summary.mean_edits)}",
    ]
    if summary.edits_by_kind:
        kinds = ", ".join(f"{kind} {count}" for kind, count in summary.edits_by_kind.items())
        lines.append(f"    by kind:                             {kinds}")
    lines += [
        f"  recognition accuracy before correction: {_pct(summary.accuracy_before)}"
        f"  ({summary.tiles_changed} of {summary.tiles_detected} detected tiles changed)",
        f"  no correction needed:                  {_pct(summary.no_correction_share)}",
        f"  accuracy after correction (valid):     {_pct(summary.accuracy_after)}"
        f"  ({summary.valid_after} of {summary.records})",
    ]
    for doc_id, message in summary.invalid:
        lines.append(f"    INVALID {doc_id}: {message}")
    return "\n".join(lines)


def per_record_lines(records: list[tuple[str, dict[str, Any]]]) -> str:
    lines = ["timestamp (UTC)       id                    seconds edits detected changed valid"]
    for doc_id, record in sorted(records, key=lambda r: _timestamp(r[1]) or datetime.min.replace(tzinfo=timezone.utc)):
        stamp = _timestamp(record)
        seconds = "-" if not _has_stats(record) else f"{record['duration_ms'] / 1000:.1f}"
        valid, _ = corrected_state_valid(record)
        lines.append(
            f"{stamp.strftime('%Y-%m-%d %H:%M:%S') if stamp else '-':<21} {doc_id:<21} "
            f"{seconds:>7} {record.get('edit_count', '-')!s:>5} {record.get('tiles_detected', '-')!s:>8} "
            f"{record.get('tiles_changed', '-')!s:>7} {'yes' if valid else 'NO'}"
        )
    return "\n".join(lines)


def load_firestore(project: str) -> list[tuple[str, dict[str, Any]]]:
    # Imported here so the offline mode and the tests need no Google libraries.
    # Not rescore_challenges._firestore_client: importing it loads the solver.
    import google.auth
    from google.auth.exceptions import DefaultCredentialsError
    from google.cloud import firestore

    try:
        credentials, _ = google.auth.default()
    except DefaultCredentialsError:
        raise SystemExit(
            "No credentials: set GOOGLE_APPLICATION_CREDENTIALS to a service-account key "
            "(Firebase console > Project settings > Service accounts), or run "
            "`gcloud auth application-default login`."
        )
    db = firestore.Client(project=project, credentials=credentials)
    return [(snap.id, snap.to_dict() or {}) for snap in db.collection(COLLECTION).stream()]


def load_file(path: Path) -> list[tuple[str, dict[str, Any]]]:
    """A JSON list of documents (an ``id`` key is used when present), or an
    object of ``{id: document}``."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict):
        return [(str(key), value) for key, value in data.items()]
    return [(str(doc.get("id", index)), doc) for index, doc in enumerate(data)]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--since", type=date.fromisoformat, help="only records from this day on (YYYY-MM-DD, UTC)")
    parser.add_argument("--project", default=DEFAULT_PROJECT)
    parser.add_argument("--from-file", type=Path, help="read documents from a JSON file instead of Firestore")
    parser.add_argument("--per-record", action="store_true", help="also print one line per record")
    args = parser.parse_args(argv)

    records = load_file(args.from_file) if args.from_file else load_firestore(args.project)
    records = since_filter(records, args.since)
    if args.per_record:
        print(per_record_lines(records))
        print()
    print(report(summarize(records), args.since))
    print("\nRead only: nothing was written.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
