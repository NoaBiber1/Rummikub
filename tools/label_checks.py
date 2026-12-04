"""Catch one tile labeled twice: two boxes in a YOLO label file with IoU > 0.5.

Real tiles never overlap that much, so such a pair is a labeling slip. It
counts a found tile as missed in every evaluation, and a pair with two
different classes teaches the classifier both. your_dataset had 46 of them
(see your_dataset/label_fixes.csv).

Evaluators stop on a duplicate (``fail=True``), because their numbers would be
wrong. Dataset builders only warn and go on.
"""

from __future__ import annotations

from pathlib import Path

DUPLICATE_IOU = 0.5


def _iou(a, b) -> float:
    ax1, ay1, ax2, ay2 = a[0] - a[2] / 2, a[1] - a[3] / 2, a[0] + a[2] / 2, a[1] + a[3] / 2
    bx1, by1, bx2, by2 = b[0] - b[2] / 2, b[1] - b[3] / 2, b[0] + b[2] / 2, b[1] + b[3] / 2
    ix = max(0.0, min(ax2, bx2) - max(ax1, bx1))
    iy = max(0.0, min(ay2, by2) - max(ay1, by1))
    inter = ix * iy
    union = a[2] * a[3] + b[2] * b[3] - inter
    return inter / union if union > 0 else 0.0


def duplicate_boxes(label: Path) -> list[str]:
    """One line per overlapping pair: 'name: lines i/j (class a/b) IoU x' (0-based lines)."""
    if not label.exists():
        return []
    rows = []
    for index, line in enumerate(label.read_text(encoding="utf-8").splitlines()):
        parts = line.split()
        if len(parts) == 5:
            rows.append((index, parts[0], tuple(float(v) for v in parts[1:5])))
    found = []
    for a in range(len(rows)):
        for b in range(a + 1, len(rows)):
            overlap = _iou(rows[a][2], rows[b][2])
            if overlap > DUPLICATE_IOU:
                found.append(f"{label.name}: lines {rows[a][0]}/{rows[b][0]} "
                             f"(class {rows[a][1]}/{rows[b][1]}) IoU {overlap:.2f}")
    return found


def check_labels(labels: list[Path], *, fail: bool) -> None:
    """Report every duplicate box in ``labels``; raise SystemExit when ``fail``."""
    found = [pair for label in labels for pair in duplicate_boxes(label)]
    if not found:
        return
    message = (f"{len(found)} pair(s) of boxes overlap with IoU > {DUPLICATE_IOU} "
               f"(one tile labeled twice); remove one box of each pair:\n  "
               + "\n  ".join(found))
    if fail:
        raise SystemExit(message)
    print(f"[warning] {message}")
