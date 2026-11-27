import io
import sys
from pathlib import Path

import pytest
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent / "tools"))

from label_checks import check_labels, duplicate_boxes  # noqa: E402

from evaluate_e2e import (  # noqa: E402
    APP_MAX_SIDE,
    Pred,
    Truth,
    app_photo_bytes,
    board_sets_valid,
    match,
    score_photo,
    summarize,
)


def _box(cx, cy, w=40, h=56):
    return (cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2)


def _pred(cx, cy, name, cls_conf=0.95, det_conf=0.9):
    return Pred(_box(cx, cy), det_conf, name, cls_conf)


# A legal board: a red run 1-3 and a group of 7s, one tile pitch (44 px) apart.
_BOARD = [
    (50, 100, "Red1"), (94, 100, "Red2"), (138, 100, "Red3"),
    (50, 300, "Red7"), (94, 300, "Blue7"), (138, 300, "Black7"),
]


def test_match_is_one_to_one_by_best_iou():
    truth = [Truth("Red1", _box(50, 100)), Truth("Red2", _box(94, 100))]
    preds = [_pred(52, 100, "Red1"), _pred(51, 100, "Red1"), _pred(94, 100, "Red2")]
    assert match(truth, preds, 0.5) == {0: 1, 1: 2}


def test_score_photo_counts_every_outcome():
    truth = [Truth(name, _box(x, y)) for x, y, name in _BOARD]
    preds = [
        _pred(50, 100, "Red1"),                    # correct
        _pred(94, 100, "Red4", cls_conf=0.5),      # wrong, below the review outline
        _pred(138, 100, "Red3", cls_conf=0.2),     # unknown: dropped by the app
        _pred(50, 300, "Red7", cls_conf=0.55),     # correct but outlined
        _pred(94, 300, "Blue7", det_conf=0.2),     # below det_conf: missed
        # Black7 has no box at all: missed
        _pred(400, 400, "Joker", cls_conf=0.9),    # extra tile on screen
        _pred(500, 400, "Joker", cls_conf=0.1),    # extra but Unknown: harmless
    ]
    s = score_photo("p.jpg", "board", truth, preds, det_conf=0.35, min_cls_conf=0.35)
    assert (s.tiles, s.correct, s.wrong, s.unknown, s.missed, s.extra) == (6, 2, 1, 1, 2, 1)
    assert s.confusions == [("Red2", "Red4")]
    assert (s.shown_wrong, s.flagged_wrong, s.flagged_correct) == (2, 1, 1)
    assert s.edits == 5 and not s.exact and not s.ready


def test_exact_board_is_ready_only_when_its_sets_are_valid():
    truth = [Truth(name, _box(x, y)) for x, y, name in _BOARD]
    good = [_pred(x, y, name) for x, y, name in _BOARD]
    s = score_photo("p.jpg", "board", truth, good, det_conf=0.35, min_cls_conf=0.35)
    assert s.exact and s.sets_valid and s.ready

    # Rack photos are not grouped.
    r = score_photo("r.jpg", "rack", truth, good, det_conf=0.35, min_cls_conf=0.35)
    assert r.sets_valid is None and r.ready

    summary = summarize([s, r])
    assert summary["all"].photos == 2 and summary["board"].ready == 1
    assert summary["all"].accuracy == 1.0


def test_board_sets_valid_rejects_an_illegal_line():
    preds = [_pred(x, y, name) for x, y, name in _BOARD]
    assert board_sets_valid(preds)
    preds[1] = _pred(94, 100, "Blue2")
    assert not board_sets_valid(preds)


def _jpeg(size, orientation=None):
    image = Image.new("RGB", size, (200, 30, 30))
    buffer = io.BytesIO()
    if orientation is None:
        image.save(buffer, "JPEG")
    else:
        exif = Image.Exif()
        exif[0x0112] = orientation
        image.save(buffer, "JPEG", exif=exif)
    return buffer.getvalue()


def test_app_photo_bytes_follows_the_app(tmp_path):
    upright = tmp_path / "upright.jpg"
    upright.write_bytes(_jpeg((800, 600)))
    assert app_photo_bytes(upright) == upright.read_bytes()

    large = tmp_path / "large.jpg"
    large.write_bytes(_jpeg((4000, 3000)))
    with Image.open(io.BytesIO(app_photo_bytes(large))) as image:
        assert image.size == (APP_MAX_SIDE, 1440)

    rotated = tmp_path / "rotated.jpg"
    rotated.write_bytes(_jpeg((800, 600), orientation=6))
    with Image.open(io.BytesIO(app_photo_bytes(rotated))) as image:
        assert image.size == (600, 800)
        assert image.getexif().get(0x0112) is None


def test_duplicate_boxes_are_reported_and_stop_evaluation(tmp_path, capsys):
    label = tmp_path / "photo.txt"
    label.write_text(
        "3 0.500 0.500 0.10 0.15\n"   # a tile
        "7 0.505 0.502 0.10 0.15\n"   # the same tile again, another class
        "3 0.620 0.500 0.10 0.15\n",  # its neighbour: touching, not a duplicate
        encoding="utf-8",
    )
    assert len(duplicate_boxes(label)) == 1
    assert "lines 0/1 (class 3/7)" in duplicate_boxes(label)[0]

    check_labels([label], fail=False)
    assert "[warning]" in capsys.readouterr().out
    with pytest.raises(SystemExit):
        check_labels([label], fail=True)

    clean = tmp_path / "clean.txt"
    clean.write_text("3 0.500 0.500 0.10 0.15\n3 0.620 0.500 0.10 0.15\n", encoding="utf-8")
    check_labels([clean, tmp_path / "missing.txt"], fail=True)
