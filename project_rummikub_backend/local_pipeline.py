"""Two-stage Rummikub tile recognition for project_rummikub_backend.

Stage 1: detect tiles   -> local Ultralytics detector weights
Stage 2: classify tiles -> local YOLO11s-cls weights (best.pt from Colab)

Environment variables
---------------------
DETECTOR_WEIGHTS    path to detect/weights/best.pt                (required)
CLS_WEIGHTS         path to classify/weights/best.pt              (required)
MIN_CLS_CONF        default 0.35; below this a tile is labelled "Unknown"
"""
from __future__ import annotations

import importlib.util
import logging
import os
from functools import lru_cache
from pathlib import Path
from types import ModuleType

import numpy as np

logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Crop helpers
# ---------------------------------------------------------------------------
# The crop geometry is defined once, in tools/tile_crops.py, and shared with
# training, evaluation and auto-labeling. Inside the repo it is loaded from
# that file by path (no sys.path changes). The Docker image is built from this
# folder only, so the same math is inlined in _workflow_view_inline() and
# tests/test_local_pipeline_crops.py checks both give identical pixels.
_TILE_CROPS_PATH = Path(__file__).resolve().parent.parent / "tools" / "tile_crops.py"


def _load_tile_crops() -> ModuleType | None:
    if not _TILE_CROPS_PATH.is_file():
        logger.info("%s not found; using the inlined crop geometry.", _TILE_CROPS_PATH)
        return None
    spec = importlib.util.spec_from_file_location("tile_crops", _TILE_CROPS_PATH)
    if spec is None or spec.loader is None:
        return None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


_TILE_CROPS = _load_tile_crops()
_HAVE_TILE_CROPS = _TILE_CROPS is not None
CLS_SIZE = _TILE_CROPS.CLS_SIZE if _TILE_CROPS else 224
# 5 % per side, the Roboflow Detection Offset step (10 % in total).
_MARGIN_PER_SIDE = _TILE_CROPS.MARGIN_PER_SIDE if _TILE_CROPS else 0.05

DET_SIZE = 1024
DET_CONF = 0.35
# Total enlargement added by the Roboflow "Detection Offset" step (10 % total,
# 5 % per side).  Kept here only for the output box scaling so that the
# coordinates returned to vision_grouping.py match the old workflow's output.
CROP_OFFSET = 0.10


# ---------------------------------------------------------------------------
# Models (loaded lazily and cached)
# ---------------------------------------------------------------------------

@lru_cache(maxsize=1)
def _classifier():
    from ultralytics import YOLO  # type: ignore[import]
    return YOLO(os.environ["CLS_WEIGHTS"])


@lru_cache(maxsize=1)
def _local_detector():
    from ultralytics import YOLO  # type: ignore[import]
    return YOLO(os.environ["DETECTOR_WEIGHTS"])


def warm_up() -> None:
    """Loads both models now, so the first recognition does not wait for them."""
    _local_detector()
    _classifier()


# ---------------------------------------------------------------------------
# Stage 1 – detection
# ---------------------------------------------------------------------------

# Sliced detection. The detector was trained on close-ups: a tile's long side
# is 8-13 % of the photo. On a photo of a whole board a tile is ~3 %, and the
# detector then boxes two or three touching tiles as one. Lowering the
# threshold or raising imgsz does not change that; showing the detector
# windows in which the tiles have their training size does.
#
# The first pass over the whole photo measures the tiles (median short side of
# its boxes; a box over several tiles in a row still has one tile's height).
# Below SLICE_TRIGGER the photo is cut into overlapping square windows sized
# so a tile's short side is SLICE_TILE_FRACTION of the window.
SLICE_TRIGGER = 0.045
SLICE_TILE_FRACTION = 0.08
SLICE_OVERLAP = 0.25
SLICE_MIN_WINDOW = 512
SLICE_NMS_IOU = 0.5
# A first-pass box keeps its place only where the windows found nothing: a
# box over several tiles that the windows split is dropped, and a tile that
# only the first pass saw is kept.
SLICE_KEEP_UNCOVERED = 0.4
# Boxes this close to a window edge that lies inside the photo are cut tiles;
# the neighbouring window holds them whole.
_EDGE_PX = 3


def _predict_xyxy(detector, images: list[np.ndarray], conf: float,
                  device=None) -> list[np.ndarray]:
    """One (N, 5) array [x1, y1, x2, y2, conf] per image."""
    extra = {} if device is None else {"device": device}
    results = detector.predict(images, imgsz=DET_SIZE, conf=conf, verbose=False, **extra)
    return [
        np.hstack([r.boxes.xyxy.cpu().numpy(), r.boxes.conf.cpu().numpy()[:, None]])
        .astype(np.float64).reshape(-1, 5)
        for r in results
    ]


def slice_window(boxes: np.ndarray, width: int, height: int) -> int | None:
    """Window side in pixels when the tiles are too small for one pass, else None."""
    if len(boxes) == 0:
        return None
    longest = max(width, height)
    short_sides = np.minimum(boxes[:, 2] - boxes[:, 0], boxes[:, 3] - boxes[:, 1])
    tile = float(np.median(short_sides))
    if tile / longest >= SLICE_TRIGGER:
        return None
    window = max(SLICE_MIN_WINDOW, round(tile / SLICE_TILE_FRACTION))
    # A window nearly as large as the photo is just the first pass again.
    return window if window < 0.8 * longest else None


def window_starts(length: int, window: int, overlap: float = SLICE_OVERLAP) -> list[int]:
    """Window offsets covering [0, length); the last window ends at the edge."""
    if window >= length:
        return [0]
    stride = max(1, int(window * (1 - overlap)))
    starts = list(range(0, length - window, stride))
    starts.append(length - window)
    return starts


def _iou_one_to_many(box: np.ndarray, others: np.ndarray) -> np.ndarray:
    ix = np.clip(np.minimum(box[2], others[:, 2]) - np.maximum(box[0], others[:, 0]), 0, None)
    iy = np.clip(np.minimum(box[3], others[:, 3]) - np.maximum(box[1], others[:, 1]), 0, None)
    inter = ix * iy
    area = (box[2] - box[0]) * (box[3] - box[1])
    areas = (others[:, 2] - others[:, 0]) * (others[:, 3] - others[:, 1])
    return inter / np.maximum(area + areas - inter, 1e-9)


def nms(boxes: np.ndarray, iou_threshold: float = SLICE_NMS_IOU) -> np.ndarray:
    """Greedy non-maximum suppression over (N, 5) boxes, highest confidence first."""
    order = np.argsort(-boxes[:, 4], kind="stable")
    keep: list[int] = []
    while len(order):
        best, order = order[0], order[1:]
        keep.append(int(best))
        if len(order):
            order = order[_iou_one_to_many(boxes[best], boxes[order]) <= iou_threshold]
    return boxes[keep]


def covered_fraction(box: np.ndarray, others: np.ndarray) -> float:
    """Share of *box*'s area that lies inside any of *others* (overlaps counted once
    per other box, capped at 1)."""
    if len(others) == 0:
        return 0.0
    ix = np.clip(np.minimum(box[2], others[:, 2]) - np.maximum(box[0], others[:, 0]), 0, None)
    iy = np.clip(np.minimum(box[3], others[:, 3]) - np.maximum(box[1], others[:, 1]), 0, None)
    area = max((box[2] - box[0]) * (box[3] - box[1]), 1e-9)
    return min(1.0, float((ix * iy).sum() / area))


def merge_sliced(full: np.ndarray, sliced: np.ndarray) -> np.ndarray:
    """Window boxes (after NMS), plus first-pass boxes the windows left uncovered."""
    sliced = nms(sliced) if len(sliced) else sliced.reshape(-1, 5)
    extra = [b for b in full if covered_fraction(b, sliced) < SLICE_KEEP_UNCOVERED]
    return np.vstack([sliced, *extra]) if extra else sliced


def _detect_sliced(detector, img_bgr: np.ndarray, window: int, conf: float,
                   device=None) -> np.ndarray:
    height, width = img_bgr.shape[:2]
    offsets = [(x, y) for y in window_starts(height, window) for x in window_starts(width, window)]
    crops = [img_bgr[y:y + window, x:x + window] for x, y in offsets]
    found = []
    for (x0, y0), boxes, crop in zip(offsets, _predict_xyxy(detector, crops, conf, device), crops):
        h, w = crop.shape[:2]
        cut = (
            ((boxes[:, 0] < _EDGE_PX) & (x0 > 0))
            | ((boxes[:, 1] < _EDGE_PX) & (y0 > 0))
            | ((boxes[:, 2] > w - _EDGE_PX) & (x0 + w < width))
            | ((boxes[:, 3] > h - _EDGE_PX) & (y0 + h < height))
        )
        kept = boxes[~cut].copy()
        kept[:, [0, 2]] += x0
        kept[:, [1, 3]] += y0
        found.append(kept)
    return np.vstack(found) if found else np.zeros((0, 5))


def detect_boxes(img_bgr: np.ndarray, detector=None, conf: float = DET_CONF,
                 device=None) -> np.ndarray:
    """Tile boxes (N, 5) [x1, y1, x2, y2, conf]; sliced when the tiles are small."""
    detector = detector or _local_detector()
    full = _predict_xyxy(detector, [img_bgr], conf, device)[0]
    height, width = img_bgr.shape[:2]
    window = slice_window(full, width, height)
    if window is None:
        return full
    return merge_sliced(full, _detect_sliced(detector, img_bgr, window, conf, device))


def detect_tiles(img_bgr: np.ndarray, detector=None, conf: float = DET_CONF,
                 device=None) -> list[dict]:
    """Run the YOLO detector locally; returns xywh centre-format boxes."""
    return [
        {"x": (x1 + x2) / 2, "y": (y1 + y2) / 2, "width": x2 - x1, "height": y2 - y1,
         "confidence": c, "class": "tile"}
        for x1, y1, x2, y2, c in detect_boxes(img_bgr, detector, conf, device).tolist()
    ]


# ---------------------------------------------------------------------------
# Crop helper
# ---------------------------------------------------------------------------

def _to_pil(img_bgr: np.ndarray):
    """The photo as an RGB PIL image; convert once per photo, not once per tile."""
    from PIL import Image  # type: ignore[import]
    import cv2

    return Image.fromarray(cv2.cvtColor(img_bgr, cv2.COLOR_BGR2RGB))


def _crop_tile_pil(image, det: dict):
    """Crop using the exact same preprocessing as tools/tile_crops.workflow_view().

    *image* is the BGR array or, cheaper for many tiles, its ``_to_pil`` copy.
    Expands the box by 5 % per side (matching the Roboflow Detection Offset
    step), clips to image boundaries, then stretches non-aspect-preserving to
    224x224.
    """
    pil_img = _to_pil(image) if isinstance(image, np.ndarray) else image

    # detector boxes are centre-format (x, y, w, h)
    x, y, w, h = det["x"], det["y"], det["width"], det["height"]
    x1 = x - w / 2
    y1 = y - h / 2
    x2 = x + w / 2
    y2 = y + h / 2

    if _TILE_CROPS is not None:
        return _TILE_CROPS.workflow_view(pil_img, (x1, y1, x2, y2), CLS_SIZE)
    return _workflow_view_inline(pil_img, (x1, y1, x2, y2), CLS_SIZE)


def _workflow_view_inline(pil_img, box_xyxy: tuple[float, float, float, float], size: int):
    """Same math as tools/tile_crops.workflow_view, for builds without tools/."""
    from PIL import Image  # type: ignore[import]

    x1, y1, x2, y2 = box_xyxy
    dx, dy = (x2 - x1) * _MARGIN_PER_SIDE, (y2 - y1) * _MARGIN_PER_SIDE
    left = max(0, round(x1 - dx))
    top = max(0, round(y1 - dy))
    right = min(pil_img.width, round(x2 + dx))
    bottom = min(pil_img.height, round(y2 + dy))
    right, bottom = max(right, left + 1), max(bottom, top + 1)
    crop = pil_img.crop((left, top, right, bottom))
    return crop.convert("RGB").resize((size, size), Image.Resampling.BILINEAR)


def _pil_to_bgr(pil_img) -> np.ndarray:
    """Convert a PIL RGB image to a BGR numpy array for Ultralytics."""
    import cv2
    arr = np.array(pil_img)          # H x W x 3, RGB uint8
    return cv2.cvtColor(arr, cv2.COLOR_RGB2BGR)


# ---------------------------------------------------------------------------
# Stage 2 – classification
# ---------------------------------------------------------------------------

def classify_crops(crops_bgr: list[np.ndarray]) -> list[tuple[str, float]]:
    """Run the YOLO classifier on a batch of BGR crop arrays."""
    if not crops_bgr:
        return []
    results = _classifier().predict(crops_bgr, imgsz=CLS_SIZE, verbose=False)
    return [(r.names[int(r.probs.top1)], float(r.probs.top1conf)) for r in results]


# ---------------------------------------------------------------------------
# Full pipeline
# ---------------------------------------------------------------------------

def recognize(image_bytes: bytes) -> dict:
    """Detect and classify all tiles in *image_bytes*.

    Returns a Roboflow-style payload::

        {
            "image": {"width": W, "height": H},
            "predictions": [
                {
                    "x": cx, "y": cy,
                    "width": w, "height": h,   # enlarged by 10 % (CROP_OFFSET)
                    "confidence": <detector conf>,
                    "class": "Blue7",           # or "Unknown" below MIN_CLS_CONF
                    "class_confidence": <cls conf>,
                },
                ...
            ]
        }

    The boxes are enlarged by ``CROP_OFFSET`` so that the coordinates match
    what the Roboflow workflow's "Detection Offset" step produced, keeping all
    thresholds in ``vision_grouping.py`` valid.
    """
    import cv2

    img_bgr = cv2.imdecode(np.frombuffer(image_bytes, np.uint8), cv2.IMREAD_COLOR)
    if img_bgr is None:
        raise ValueError("invalid or unreadable image")

    dets = detect_tiles(img_bgr)

    # Build crops using the PIL-based helper so preprocessing exactly matches
    # what the classifier was trained on (via tools/tile_crops.workflow_view).
    pil_img = _to_pil(img_bgr)
    crops_bgr = [_pil_to_bgr(_crop_tile_pil(pil_img, d)) for d in dets]
    labels = classify_crops(crops_bgr)

    min_conf = float(os.environ.get("MIN_CLS_CONF", "0.35"))
    preds = []
    for d, (name, p) in zip(dets, labels):
        preds.append({
            # Boxes enlarged to match the old Roboflow Detection Offset output
            # so vision_grouping.py spatial thresholds remain valid.
            "x":      d["x"],
            "y":      d["y"],
            "width":  d["width"]  * (1 + CROP_OFFSET),
            "height": d["height"] * (1 + CROP_OFFSET),
            "confidence":       d.get("confidence", 0.0),
            "class":            name if p >= min_conf else "Unknown",
            "class_confidence": p,
        })

    return {
        "image":       {"width": img_bgr.shape[1], "height": img_bgr.shape[0]},
        "predictions": preds,
    }
