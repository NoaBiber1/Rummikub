#!/usr/bin/env python3
"""End-to-end recognition score on labeled board and rack photos, as the app sees it.

Every photo goes the app's way: it is prepared like the Flutter app prepares it
(upright and within the app's size limit keeps its bytes, otherwise EXIF baked in,
resized and JPEG 85; the limit is 3200 px for board photos and 1920 px for rack
photos), decoded like the backend decodes it, and run through the backend's own
detection (sliced when the tiles are small) and crop code
(project_rummikub_backend/local_pipeline.py). ``--no-slice`` turns slicing off. Then the app's rules apply:
a box whose class confidence is below MIN_CLS_CONF comes back "Unknown" and the
app drops it, and a tile below the review threshold (VISION_LOW_CONFIDENCE) is
outlined for the user. Board photos are grouped with vision_grouping.py.

A test set has a ``board/`` and a ``rack/`` folder, each with ``images/`` and
``labels/`` (53-class YOLO txt, class names from ``data.yaml`` next to them, or
``--classes``). Labels are read in the upright frame of the photo (EXIF applied).

    python tools/evaluate_e2e.py --test datasets/own_test \\
        --detector detect/best.pt --classifier classify/best.pt classify_v2/best.pt \\
        --det-conf 0.25 0.35 --min-cls-conf 0.2 0.35 0.5

Each detector runs once at the lowest --det-conf and each classifier once per
box, so a threshold sweep costs no extra inference. (Sliced detection merges its
windows at that lowest threshold, so a higher --det-conf in a sweep is close to,
not exactly, what the backend would return at that threshold.) Per tile:

    correct  matched by IoU and classified right
    wrong    matched, classified as another tile
    unknown  matched, class confidence below the cutoff: the app drops it
    missed   no detector box
    extra    a box on no labeled tile that the app still shows

A photo is *exact* when every tile is correct and nothing is extra. A board
photo is *ready* when it is exact and every set the grouping builds is valid,
i.e. it could be solved with no correction at all.
"""

from __future__ import annotations

import argparse
import importlib.util
import io
import json
import math
import os
import sys
from collections import Counter
from dataclasses import asdict, dataclass, field
from pathlib import Path
from types import ModuleType

import numpy as np
import yaml
from PIL import Image, ImageOps

from label_checks import check_labels

REPO = Path(__file__).resolve().parent.parent
BACKEND = REPO / "project_rummikub_backend"
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png"}
KINDS = ("board", "rack")

# What the Flutter app sends (lib/services/vision_image.dart).
APP_MAX_SIDE = 1920
APP_BOARD_MAX_SIDE = 3200
APP_JPEG_QUALITY = 85
# VISION_LOW_CONFIDENCE default in lib/config/vision_config.dart.
APP_LOW_CONFIDENCE = 0.6
_EXIF_ORIENTATION = 0x0112


def _load_backend_module(name: str) -> ModuleType:
    """Import a backend module by path; its own imports (models, validator) resolve too."""
    if str(BACKEND) not in sys.path:
        sys.path.insert(0, str(BACKEND))
    spec = importlib.util.spec_from_file_location(name, BACKEND / f"{name}.py")
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


pipeline = _load_backend_module("local_pipeline")
grouping = _load_backend_module("vision_grouping")


@dataclass(frozen=True)
class Truth:
    name: str
    box: tuple[float, float, float, float]  # xyxy, pixels


@dataclass(frozen=True)
class Pred:
    box: tuple[float, float, float, float]  # raw detector box, xyxy
    det_conf: float
    name: str
    cls_conf: float


@dataclass
class PhotoScore:
    photo: str
    kind: str
    tiles: int = 0
    correct: int = 0
    wrong: int = 0
    unknown: int = 0
    missed: int = 0
    extra: int = 0
    shown_wrong: int = 0  # wrong + extra: tiles on screen that the user must fix
    flagged_wrong: int = 0
    flagged_correct: int = 0
    sets_valid: bool | None = None  # board only
    confusions: list[tuple[str, str]] = field(default_factory=list)

    @property
    def exact(self) -> bool:
        return self.correct == self.tiles and self.extra == 0

    @property
    def ready(self) -> bool:
        return self.exact and self.sets_valid is not False

    @property
    def edits(self) -> int:
        return self.wrong + self.unknown + self.missed + self.extra


# ---------------------------------------------------------------------------
# Scoring (pure, no models)
# ---------------------------------------------------------------------------

def iou(a, b) -> float:
    ix = max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
    iy = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    inter = ix * iy
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / union if union > 0 else 0.0


def match(truth: list[Truth], preds: list[Pred], threshold: float) -> dict[int, int]:
    """Greedy one-to-one match by IoU (as tools/evaluate_detector.py): truth -> pred index."""
    pairs = sorted(
        ((iou(t.box, p.box), ti, pi) for ti, t in enumerate(truth) for pi, p in enumerate(preds)),
        reverse=True,
    )
    matched: dict[int, int] = {}
    used: set[int] = set()
    for score, ti, pi in pairs:
        if score < threshold:
            break
        if ti in matched or pi in used:
            continue
        matched[ti] = pi
        used.add(pi)
    return matched


def board_sets_valid(shown: list[Pred]) -> bool:
    """Group the shown tiles as the backend does and check every set is legal."""
    if not shown:
        return True
    predictions = []
    for index, p in enumerate(shown):
        x1, y1, x2, y2 = p.box
        # /vision/workflow enlarges boxes by CROP_OFFSET; the grouping expects that.
        predictions.append({
            "detection_id": f"p{index}",
            "x": (x1 + x2) / 2,
            "y": (y1 + y2) / 2,
            "width": (x2 - x1) * (1 + pipeline.CROP_OFFSET),
            "height": (y2 - y1) * (1 + pipeline.CROP_OFFSET),
            "confidence": p.det_conf,
            "class": p.name,
        })
    # A board photo holds no rack: an infinite boundary keeps every row on the board.
    result = grouping.group_vision_detections(
        {"predictions": predictions},
        options=grouping.GroupingOptions(rack_boundary_y=math.inf),
    )
    return (
        not result["unassigned_detection_ids"]
        and all(meld["is_valid"] for meld in result["board_melds"])
    )


def score_photo(
    photo: str,
    kind: str,
    truth: list[Truth],
    preds: list[Pred],
    *,
    det_conf: float,
    min_cls_conf: float,
    low_conf: float = APP_LOW_CONFIDENCE,
    iou_threshold: float = 0.5,
) -> PhotoScore:
    boxes = [p for p in preds if p.det_conf >= det_conf]
    matched = match(truth, boxes, iou_threshold)
    score = PhotoScore(photo=photo, kind=kind, tiles=len(truth))
    for ti, t in enumerate(truth):
        if ti not in matched:
            score.missed += 1
            continue
        p = boxes[matched[ti]]
        if p.cls_conf < min_cls_conf:
            score.unknown += 1
        elif p.name == t.name:
            score.correct += 1
            score.flagged_correct += p.cls_conf < low_conf
        else:
            score.wrong += 1
            score.flagged_wrong += p.cls_conf < low_conf
            score.confusions.append((t.name, p.name))
    used = set(matched.values())
    for pi, p in enumerate(boxes):
        if pi not in used and p.cls_conf >= min_cls_conf:
            score.extra += 1
            score.flagged_wrong += p.cls_conf < low_conf
    score.shown_wrong = score.wrong + score.extra
    if kind == "board":
        score.sets_valid = board_sets_valid([p for p in boxes if p.cls_conf >= min_cls_conf])
    return score


@dataclass
class Summary:
    photos: int = 0
    tiles: int = 0
    correct: int = 0
    wrong: int = 0
    unknown: int = 0
    missed: int = 0
    extra: int = 0
    exact: int = 0
    ready: int = 0
    edits: int = 0
    shown_wrong: int = 0
    flagged_wrong: int = 0
    flagged_correct: int = 0

    def add(self, s: PhotoScore) -> None:
        self.photos += 1
        for name in ("tiles", "correct", "wrong", "unknown", "missed", "extra",
                     "edits", "shown_wrong", "flagged_wrong", "flagged_correct"):
            setattr(self, name, getattr(self, name) + getattr(s, name))
        self.exact += s.exact
        self.ready += s.ready

    @property
    def accuracy(self) -> float:
        return self.correct / self.tiles if self.tiles else 0.0


def summarize(scores: list[PhotoScore]) -> dict[str, Summary]:
    out = {kind: Summary() for kind in (*KINDS, "all")}
    for s in scores:
        out[s.kind].add(s)
        out["all"].add(s)
    return out


# ---------------------------------------------------------------------------
# Photos and labels
# ---------------------------------------------------------------------------

def app_photo_bytes(path: Path, max_side: int = APP_MAX_SIDE) -> bytes:
    """The bytes the app would send for this photo (see prepareVisionJpeg)."""
    raw = path.read_bytes()
    with Image.open(io.BytesIO(raw)) as image:
        orientation = image.getexif().get(_EXIF_ORIENTATION, 1)
        if orientation in (0, 1) and max(image.size) <= max_side and image.format == "JPEG":
            return raw
        upright = ImageOps.exif_transpose(image).convert("RGB")
    if max(upright.size) > max_side:
        scale = max_side / max(upright.size)
        upright = upright.resize(
            (round(upright.width * scale), round(upright.height * scale)),
            Image.Resampling.BILINEAR,
        )
    buffer = io.BytesIO()
    upright.save(buffer, "JPEG", quality=APP_JPEG_QUALITY, subsampling=0)
    return buffer.getvalue()


def read_truth(label: Path, names: list[str], width: int, height: int) -> list[Truth]:
    truth = []
    for line in label.read_text(encoding="utf-8").splitlines():
        parts = line.split()
        if len(parts) < 5:
            continue
        xc, yc, w, h = (float(v) for v in parts[1:5])
        truth.append(Truth(
            names[int(parts[0])],
            ((xc - w / 2) * width, (yc - h / 2) * height,
             (xc + w / 2) * width, (yc + h / 2) * height),
        ))
    return truth


def label_path(test_dir: Path, kind: str, image: Path) -> Path:
    return test_dir / kind / "labels" / f"{image.stem}.txt"


def photo_sets(test_dir: Path) -> list[tuple[str, Path]]:
    found = []
    for kind in KINDS:
        folder = test_dir / kind / "images"
        if not folder.is_dir():
            continue
        for image in sorted(folder.iterdir()):
            if image.suffix.lower() not in IMAGE_SUFFIXES:
                continue
            if label_path(test_dir, kind, image).exists():
                found.append((kind, image))
            else:
                print(f"skipped (no label file): {kind}/{image.name}")
    if not found:
        raise SystemExit(f"no labeled photos under {test_dir}/board or {test_dir}/rack")
    return found


def class_names(test_dir: Path, override: Path | None) -> list[str]:
    path = override or test_dir / "data.yaml"
    if not path.is_file():
        raise SystemExit(f"class names not found: {path} (pass --classes)")
    names = yaml.safe_load(path.read_text(encoding="utf-8"))["names"]
    return list(names.values()) if isinstance(names, dict) else list(names)


# ---------------------------------------------------------------------------
# Inference
# ---------------------------------------------------------------------------

def recognize_all(
    photos: list[tuple[str, Path]],
    detector_path: str,
    classifier_paths: list[str],
    min_det_conf: float,
    device: str | None,
    board_max_side: int = APP_BOARD_MAX_SIDE,
) -> tuple[dict[str, list[list[Pred]]], list[tuple[int, int]]]:
    """Raw predictions per classifier per photo, plus each photo's decoded size."""
    import cv2
    from ultralytics import YOLO

    detector = YOLO(detector_path)
    classifiers = {path: YOLO(path) for path in classifier_paths}
    preds: dict[str, list[list[Pred]]] = {path: [] for path in classifier_paths}
    sizes = []
    for kind, image_path in photos:
        data = app_photo_bytes(
            image_path, board_max_side if kind == "board" else APP_MAX_SIDE
        )
        img_bgr = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
        if img_bgr is None:
            raise SystemExit(f"unreadable image: {image_path}")
        sizes.append((img_bgr.shape[1], img_bgr.shape[0]))
        dets = pipeline.detect_tiles(img_bgr, detector, min_det_conf, device=device)
        pil_img = pipeline._to_pil(img_bgr)
        crops = [pipeline._pil_to_bgr(pipeline._crop_tile_pil(pil_img, d)) for d in dets]
        for path, classifier in classifiers.items():
            classified = (
                classifier.predict(crops, imgsz=pipeline.CLS_SIZE, device=device, verbose=False)
                if crops else []
            )
            preds[path].append([
                Pred(
                    box=(d["x"] - d["width"] / 2, d["y"] - d["height"] / 2,
                         d["x"] + d["width"] / 2, d["y"] + d["height"] / 2),
                    det_conf=float(d["confidence"]),
                    name=r.names[int(r.probs.top1)],
                    cls_conf=float(r.probs.top1conf),
                )
                for d, r in zip(dets, classified)
            ])
    return preds, sizes


# ---------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------

def _pct(n: int, d: int) -> str:
    return f"{n}/{d} = {n / d:.3f}" if d else "-"


def print_report(title: str, scores: list[PhotoScore], low_conf: float, per_photo: bool) -> None:
    summary = summarize(scores)
    print(f"\n== {title}")
    header = ("", "photos", "tiles", "correct", "wrong", "unknown", "missed", "extra",
              "exact", "ready")
    print("  " + "".join(f"{h:>9}" for h in header))
    for kind in (*KINDS, "all"):
        s = summary[kind]
        if not s.photos:
            continue
        row = (kind, s.photos, s.tiles, s.correct, s.wrong, s.unknown, s.missed, s.extra,
               s.exact, s.ready)
        print("  " + "".join(f"{v:>9}" for v in row))
    a = summary["all"]
    print(f"  tile accuracy (correct / labeled):  {_pct(a.correct, a.tiles)}")
    print(f"  exact photos:                       {_pct(a.exact, a.photos)}")
    print(f"  ready to solve (no correction):     {_pct(a.ready, a.photos)}")
    print(f"  fixes per photo (mean):             {a.edits / max(1, a.photos):.2f}")
    print(f"  outline below {low_conf:.2f} catches wrong tiles: {_pct(a.flagged_wrong, a.shown_wrong)}"
          f"; also outlines {_pct(a.flagged_correct, a.correct)} correct tiles")
    grouping_only = [s.photo for s in scores if s.exact and s.sets_valid is False]
    if grouping_only:
        print(f"  tiles right but grouping invalid: {', '.join(grouping_only)}")
    confusions = Counter(pair for s in scores for pair in s.confusions)
    if confusions:
        print("  most common confusions (truth -> predicted):")
        for (truth, predicted), count in confusions.most_common(15):
            print(f"    {truth} -> {predicted}: {count}")
    if per_photo:
        for s in scores:
            sets = "" if s.sets_valid is None else f" sets={'ok' if s.sets_valid else 'INVALID'}"
            print(f"    {s.kind:5s} {s.photo[:36]:36s} tiles={s.tiles:3d} correct={s.correct:3d} "
                  f"wrong={s.wrong} unknown={s.unknown} missed={s.missed} extra={s.extra}{sets}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--test", type=Path, default=Path("datasets/own_test"))
    parser.add_argument("--detector", nargs="+", required=True)
    parser.add_argument("--classifier", nargs="+", required=True)
    parser.add_argument("--classes", type=Path, default=None,
                        help="data.yaml with the label class names (default: <test>/data.yaml)")
    parser.add_argument("--det-conf", type=float, nargs="+", default=[pipeline.DET_CONF])
    parser.add_argument("--min-cls-conf", type=float, nargs="+",
                        default=[float(os.environ.get("MIN_CLS_CONF", "0.35"))])
    parser.add_argument("--low-conf", type=float, default=APP_LOW_CONFIDENCE,
                        help="the app's review outline threshold (VISION_LOW_CONFIDENCE)")
    parser.add_argument("--iou", type=float, default=0.5)
    parser.add_argument("--device", default=None)
    parser.add_argument("--per-photo", action="store_true")
    parser.add_argument("--no-slice", action="store_true",
                        help="one detector pass per photo, as before sliced detection")
    parser.add_argument("--board-max-side", type=int, default=APP_BOARD_MAX_SIDE,
                        help="longest side of board photos (the app sent 1920 before slicing)")
    parser.add_argument("--json", type=Path, default=None, help="also write every score here")
    args = parser.parse_args()

    if args.no_slice:
        pipeline.SLICE_TRIGGER = 0.0
    names = class_names(args.test, args.classes)
    photos = photo_sets(args.test)
    # A tile labeled twice would count as missed every time.
    check_labels([label_path(args.test, kind, image) for kind, image in photos], fail=True)
    print(f"{len(photos)} photos: "
          + ", ".join(f"{sum(k == kind for k, _ in photos)} {kind}" for kind in KINDS))

    runs = []
    for detector in args.detector:
        preds, sizes = recognize_all(photos, detector, args.classifier, min(args.det_conf),
                                     args.device, args.board_max_side)
        truths = [
            read_truth(label_path(args.test, kind, image), names, width, height)
            for (kind, image), (width, height) in zip(photos, sizes)
        ]
        for classifier in args.classifier:
            for det_conf in args.det_conf:
                for min_cls_conf in args.min_cls_conf:
                    scores = [
                        score_photo(image.name, kind, truth, photo_preds,
                                    det_conf=det_conf, min_cls_conf=min_cls_conf,
                                    low_conf=args.low_conf, iou_threshold=args.iou)
                        for (kind, image), truth, photo_preds
                        in zip(photos, truths, preds[classifier])
                    ]
                    title = (f"{detector} + {classifier}  "
                             f"(det_conf {det_conf}, min_cls_conf {min_cls_conf})")
                    print_report(title, scores, args.low_conf, args.per_photo)
                    runs.append({
                        "detector": detector, "classifier": classifier,
                        "det_conf": det_conf, "min_cls_conf": min_cls_conf,
                        "summary": summarize(scores)["all"],
                        "photos": scores,
                    })

    if len(runs) > 1:
        print("\n== Ranking (tile accuracy, then ready photos, then exact photos)")
        ranked = sorted(
            runs,
            key=lambda r: (r["summary"].accuracy, r["summary"].ready, r["summary"].exact),
            reverse=True,
        )
        for r in ranked:
            s = r["summary"]
            print(f"  {s.accuracy:.3f}  ready {s.ready:2d}/{s.photos:<2d}  exact {s.exact:2d}  "
                  f"{r['detector']} + {r['classifier']}  "
                  f"det {r['det_conf']} cls {r['min_cls_conf']}")

    if args.json:
        args.json.write_text(json.dumps([
            {**{k: v for k, v in r.items() if k not in ("summary", "photos")},
             "summary": asdict(r["summary"]),
             "photos": [{**asdict(s), "exact": s.exact, "ready": s.ready} for s in r["photos"]]}
            for r in runs
        ], indent=2), encoding="utf-8")
        print(f"\nwrote {args.json}")


if __name__ == "__main__":
    main()
