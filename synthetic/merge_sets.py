#!/usr/bin/env python3
"""Merge several generate_scenes.py outputs (e.g. run in parallel with different seeds) into one."""
import argparse
import csv
import os
import shutil
from collections import Counter
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("--out", type=Path, required=True)
ap.add_argument("parts", type=Path, nargs="+")
args = ap.parse_args()
out = args.out
rows = []
for part in args.parts:
    for sub in ("train/images", "train/labels", "detector/train/images", "detector/train/labels", "preview"):
        (out / sub).mkdir(parents=True, exist_ok=True)
        for f in (part / sub).iterdir():
            dst = out / sub / f.name
            if not dst.exists():
                shutil.copy2(f, dst)
    for d in (part / "crops").iterdir():
        (out / "crops" / d.name).mkdir(parents=True, exist_ok=True)
        for f in d.iterdir():
            shutil.copy2(f, out / "crops" / d.name / f.name)
    rows += list(csv.DictReader(open(part / "manifest.csv")))
    for f in ("data.yaml", "detector/data.yaml"):
        shutil.copy2(part / f, out / f)
# hard links again in the merged copy, to save space
for f in (out / "detector/train/images").iterdir():
    f.unlink()
    try:
        os.link(out / "train/images" / f.name, f)
    except OSError:
        shutil.copy2(out / "train/images" / f.name, f)
with open(out / "manifest.csv", "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
    w.writeheader()
    w.writerows(rows)
names = [l.split(": ", 1)[1].strip() for l in (out / "data.yaml").read_text().splitlines()[1:]]
boxes = Counter(r["cls"] for r in rows)
crops = Counter(d.name for d in (out / "crops").iterdir() for _ in d.iterdir())
rec = {r["cls"] for r in rows if r["recolored"] == "1"}
scenes = Counter()
seen = set()
for r in rows:
    if r["image"] not in seen:
        seen.add(r["image"])
        scenes[r["scene"]] += 1
n_img = len(list((out / "train/images").iterdir()))
lines = [f"images: {n_img}  scenes: {dict(scenes)}  labeled tiles: {len(rows)}  "
         f"upside down: {sum(r['upside_down'] == '1' for r in rows)}",
         "", f"{'class':10s} {'boxes':>6s} {'crops':>6s}  source"]
for n in names:
    src = "recolored" if n in rec else ("real" if boxes[n] else "NONE - needs photos")
    lines.append(f"{n:10s} {boxes[n]:6d} {crops[n]:6d}  {src}")
(out / "report.txt").write_text("\n".join(lines) + "\n")
print("\n".join(lines))
