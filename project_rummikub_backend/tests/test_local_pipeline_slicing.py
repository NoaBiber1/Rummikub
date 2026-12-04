"""Sliced detection: whole-board photos with small tiles are detected in windows.

No model is loaded. A fake detector reads each image's position in the photo
from its first pixel (the test photo encodes x and y in its pixel values), so
it knows which window it was given and can answer like the real detector:
on the whole photo it boxes touching tiles in pairs, in a window it boxes each
tile, and a tile cut by the window edge comes back as a box at that edge.
"""
import numpy as np
import pytest

import local_pipeline as lp


def _coded_photo(width: int, height: int) -> np.ndarray:
    """Each pixel's (x, y), packed into its three uint8 channels."""
    ys, xs = np.mgrid[0:height, 0:width]
    img = np.zeros((height, width, 3), np.uint8)
    img[..., 0] = xs & 0xFF
    img[..., 1] = ys & 0xFF
    img[..., 2] = ((xs >> 8) & 0xF) | (((ys >> 8) & 0xF) << 4)
    return img


def _origin(img: np.ndarray) -> tuple[int, int]:
    b0, b1, b2 = (int(v) for v in img[0, 0])
    return b0 | ((b2 & 0xF) << 8), b1 | ((b2 >> 4) << 8)


# A board photo: 24 rows of touching tiles, 40x56 px each (2 % of the photo).
PHOTO_W, PHOTO_H = 2000, 1500
TILE_W, TILE_H = 40, 56
TILES = np.array([
    [x, y, x + TILE_W, y + TILE_H]
    for y in range(60, 1400, 120)
    for x in range(80, 1880, 160)
    for x in (x, x + TILE_W)  # two touching tiles
], dtype=float)
# Only the whole-photo pass sees this one (e.g. a tile the windows miss).
LONE_TILE = np.array([1900.0, 1420.0, 1940.0, 1476.0])


class FakeDetector:
    def __init__(self):
        self.calls: list[list[tuple[int, int, int, int]]] = []

    def answer(self, img: np.ndarray) -> np.ndarray:
        x0, y0 = _origin(img)
        h, w = img.shape[:2]
        if (w, h) == (PHOTO_W, PHOTO_H):
            # The whole photo: each touching pair becomes one box.
            pairs = [np.r_[TILES[i, :2], TILES[i + 1, 2:]] for i in range(0, len(TILES), 2)]
            boxes = np.vstack(pairs + [LONE_TILE])
        else:
            boxes = TILES - [x0, y0, x0, y0]
            boxes = np.clip(boxes, 0, [w, h, w, h])
            visible = (boxes[:, 2] - boxes[:, 0] > 5) & (boxes[:, 3] - boxes[:, 1] > 5)
            boxes = boxes[visible]
        return np.hstack([boxes, np.full((len(boxes), 1), 0.9)])

    def __call__(self, detector, images, conf, device=None):
        self.calls.append([(*_origin(i), i.shape[1], i.shape[0]) for i in images])
        return [self.answer(i) for i in images]


@pytest.fixture
def fake(monkeypatch):
    detector = FakeDetector()
    monkeypatch.setattr(lp, "_predict_xyxy", detector)
    return detector


def _iou_matrix(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    return np.array([lp._iou_one_to_many(box, b) for box in a])


def test_small_tiles_are_found_one_box_each(fake):
    boxes = lp.detect_boxes(_coded_photo(PHOTO_W, PHOTO_H), detector=object())

    expected = np.vstack([TILES, LONE_TILE])
    assert len(boxes) == len(expected)
    best = _iou_matrix(expected, boxes[:, :4]).max(axis=1)
    assert best.min() > 0.99  # every tile whole, none cut at a window edge
    assert len(fake.calls) == 2  # the whole photo, then all windows in one batch
    assert len(fake.calls[1]) > 1


def test_close_up_photos_keep_one_pass(fake, monkeypatch):
    # Tiles of a close-up: well above the slicing trigger.
    big = np.array([[100, 100, 260, 320, 0.9], [270, 100, 430, 320, 0.9]], dtype=float)
    monkeypatch.setattr(lp, "_predict_xyxy", lambda *_a, **_k: [big])

    boxes = lp.detect_boxes(_coded_photo(1920, 1440), detector=object())

    assert np.array_equal(boxes, big)


def test_slice_window_follows_the_tile_size():
    tiles = np.array([[0, 0, 48, 64, 0.9]] * 5, dtype=float)
    assert lp.slice_window(tiles, 2000, 1500) == round(48 / lp.SLICE_TILE_FRACTION)
    assert lp.slice_window(tiles * [4, 4, 4, 4, 1], 2000, 1500) is None  # 9.6 % tiles
    # Never smaller than SLICE_MIN_WINDOW.
    assert lp.slice_window(tiles * [0.5, 0.5, 0.5, 0.5, 1], 2000, 1500) == lp.SLICE_MIN_WINDOW
    assert lp.slice_window(np.zeros((0, 5)), 2000, 1500) is None
    # A window nearly as large as the photo would only repeat the first pass.
    assert lp.slice_window(tiles, 600, 400) is None


@pytest.mark.parametrize("length,window", [(2000, 500), (1500, 499), (1000, 1000), (800, 1200)])
def test_windows_cover_the_photo_and_end_at_its_edge(length, window):
    starts = lp.window_starts(length, window)
    covered = np.zeros(length, bool)
    for s in starts:
        covered[s:s + window] = True
    assert covered.all()
    assert starts[0] == 0
    assert starts[-1] == max(0, length - window)


def test_nms_keeps_the_most_confident_of_overlapping_boxes():
    boxes = np.array([
        [0, 0, 40, 56, 0.6],
        [1, 1, 41, 57, 0.9],  # same tile, more confident
        [100, 0, 140, 56, 0.5],
    ])
    kept = lp.nms(boxes)
    assert kept[:, 4].tolist() == [0.9, 0.5]


def test_merge_drops_a_first_pass_box_the_windows_split():
    pair = np.array([[0, 0, 80, 56, 0.9]])  # one box over two tiles
    lone = np.array([[300, 0, 340, 56, 0.8]])
    sliced = np.array([[0, 0, 40, 56, 0.9], [40, 0, 80, 56, 0.9]])

    merged = lp.merge_sliced(np.vstack([pair, lone]), sliced)

    assert sorted(map(tuple, merged[:, :4].tolist())) == [
        (0, 0, 40, 56), (40, 0, 80, 56), (300, 0, 340, 56),
    ]


def test_covered_fraction_is_capped_at_one():
    box = np.array([0, 0, 10, 10, 1.0])
    twice = np.array([[0, 0, 10, 10, 1.0], [0, 0, 10, 10, 1.0]])
    assert lp.covered_fraction(box, twice) == 1.0
    assert lp.covered_fraction(box, np.zeros((0, 5))) == 0.0
