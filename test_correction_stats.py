import json
import sys
from datetime import date, datetime, timezone
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent / "tools"))

from correction_stats import corrected_state_valid, main, since_filter, summarize  # noqa: E402


def _tile(tile_id, color, value):
    return {"id": tile_id, "color": color, "value": value}


def _run(set_id, color, start, prefix):
    tiles = [_tile(f"{prefix}{v}", color, v) for v in range(start, start + 3)]
    return {"id": set_id, "type": "RUN", "tiles": tiles}


VALID_STATE = {
    "board": [_run("s1", "RED", 3, "r"), _run("s2", "BLUE", 7, "b")],
    "rack": [_tile("k1", "BLACK", 11), _tile("k2", "JOKER", 0)],
}
# A "run" with a gap: what an uncorrected misreading looks like.
INVALID_STATE = {
    "board": [{"id": "s1", "type": "RUN", "tiles": [
        _tile("a", "RED", 3), _tile("b", "RED", 4), _tile("c", "RED", 6)]}],
    "rack": [],
}


def _record(day, duration_ms, edits, detected, changed, state=VALID_STATE):
    return {
        "vision_output": VALID_STATE,
        "user_corrected_output": state,
        "timestamp": datetime(2026, 12, day, 12, 0, tzinfo=timezone.utc),
        "duration_ms": duration_ms,
        "edits": edits,
        "edit_count": sum(edits.values()),
        "tiles_detected": detected,
        "tiles_changed": changed,
    }


RECORDS = [
    ("a", _record(21, 30_000, {"edit": 2, "delete": 1}, 20, 3)),
    ("b", _record(21, 10_000, {}, 10, 0)),
    ("c", _record(22, 50_000, {"edit": 1, "add": 1, "move": 2}, 10, 2)),
]


def test_averages_on_hand_made_records():
    s = summarize(RECORDS)
    assert s.records == 3 and s.with_stats == 3
    assert s.mean_seconds == pytest.approx(30.0)
    assert s.median_seconds == pytest.approx(30.0)
    assert s.mean_edits == pytest.approx(7 / 3)
    assert s.edits_by_kind == {"edit": 3, "move": 2, "delete": 1, "add": 1}
    assert (s.tiles_detected, s.tiles_changed) == (40, 5)
    assert s.accuracy_before == pytest.approx(1 - 5 / 40)
    assert s.no_correction_share == pytest.approx(1 / 3)
    assert s.accuracy_after == 1.0 and s.invalid == []


def test_invalid_corrected_state_is_counted_and_named():
    records = RECORDS + [("bad", _record(22, 20_000, {}, 3, 0, state=INVALID_STATE))]
    s = summarize(records)
    assert s.valid_after == 3
    assert s.accuracy_after == pytest.approx(3 / 4)
    assert [doc_id for doc_id, _ in s.invalid] == ["bad"]


def test_too_many_copies_fails_tile_counts():
    state = {"board": [_run("s1", "RED", 3, "x"), _run("s2", "RED", 3, "y"), _run("s3", "RED", 3, "z")], "rack": []}
    ok, message = corrected_state_valid({"user_corrected_output": state})
    assert not ok and "copies" in message


def test_records_without_stats_only_count_for_validity():
    old = {"vision_output": VALID_STATE, "user_corrected_output": VALID_STATE,
           "timestamp": datetime(2026, 12, 22, tzinfo=timezone.utc)}
    s = summarize(RECORDS + [("old", old)])
    assert s.records == 4 and s.with_stats == 3
    assert s.mean_seconds == pytest.approx(30.0)
    assert s.accuracy_after == 1.0


def test_since_keeps_that_day_on_and_drops_undated():
    undated = dict(RECORDS[0][1])
    del undated["timestamp"]
    kept = since_filter(RECORDS + [("x", undated)], date(2026, 12, 22))
    assert [doc_id for doc_id, _ in kept] == ["c"]
    assert len(since_filter(RECORDS, None)) == 3


def test_main_reads_a_file(tmp_path, capsys):
    docs = [{"id": doc_id, **{**rec, "timestamp": rec["timestamp"].isoformat()}} for doc_id, rec in RECORDS]
    path = tmp_path / "export.json"
    path.write_text(json.dumps(docs), encoding="utf-8")
    assert main(["--from-file", str(path), "--since", "2026-12-21", "--per-record"]) == 0
    out = capsys.readouterr().out
    assert "records:                               3" in out
    assert "87.5%" in out and "100.0%" in out
    assert "nothing was written" in out
