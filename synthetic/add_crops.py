#!/usr/bin/env python3
"""Classifier dataset with the synthetic crops added to train only.

    datasets/tiles_cls_v2  (untouched, the current classifier's data)
    datasets/tiles_cls_v3  (copy of it + <synthetic>/crops/<Class>/*.jpg in train/<Class>)

Validation stays as it is in the base set: synthetic crops are never put in val,
so the scores still say how the model does on real photos.
Needs only the standard library.
"""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, default=Path("datasets/tiles_cls_v2"))
    parser.add_argument("--synthetic", type=Path, default=Path("datasets/synthetic_own"))
    parser.add_argument("--out", type=Path, default=Path("datasets/tiles_cls_v3"))
    args = parser.parse_args()

    crops = args.synthetic / "crops"
    if not (args.base / "train").is_dir():
        raise SystemExit(f"{args.base / 'train'} not found: build the base classifier set first (TRAINING.md).")
    if not crops.is_dir():
        raise SystemExit(f"{crops} not found: run synthetic/generate_scenes.py first.")
    if args.out.resolve() in (args.base.resolve(), args.synthetic.resolve()):
        raise SystemExit("--out must be a new folder.")

    known = {d.name for d in (args.base / "train").iterdir() if d.is_dir()}
    if args.out.exists():
        shutil.rmtree(args.out)
    shutil.copytree(args.base, args.out)

    added = 0
    for class_dir in sorted(d for d in crops.iterdir() if d.is_dir()):
        if class_dir.name not in known:
            raise SystemExit(f"Class {class_dir.name} is not in {args.base / 'train'}.")
        for crop in sorted(class_dir.glob("*.jpg")):
            shutil.copy2(crop, args.out / "train" / class_dir.name / crop.name)
            added += 1
    print(f"Wrote {args.out}: {added} synthetic crops added to train, val unchanged.")


if __name__ == "__main__":
    main()
