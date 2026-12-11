#!/usr/bin/env python3
"""One row per class: every cut-out tile with that label, to check the labels by eye."""
import csv, sys
from collections import defaultdict
from pathlib import Path
from PIL import Image, ImageDraw
ext = Path(sys.argv[1]); out = Path(sys.argv[2])
groups = defaultdict(list)
for r in csv.DictReader(open(ext / "labels.csv")):
    if r["label"] != "DROP":
        groups[r["label"]].append(r["tile"])
names = sorted(groups)
cw, ch, lw = 70, 100, 90
cols = max(len(v) for v in groups.values())
sheet = Image.new("RGB", (lw + cols * cw, len(names) * ch), (50, 50, 50))
d = ImageDraw.Draw(sheet)
for i, n in enumerate(names):
    d.text((5, i * ch + 40), n, fill=(255, 255, 0))
    for j, t in enumerate(groups[n]):
        im = Image.open(ext / "tiles" / f"{t}.png"); im.thumbnail((cw - 6, ch - 6))
        sheet.paste(im, (lw + j * cw + 3, i * ch + 3), im)
sheet.save(out, quality=88)
print(sheet.size)
