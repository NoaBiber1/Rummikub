#!/usr/bin/env python3
"""Cut every whole, face-up tile out of photos of tiles lying apart on a table.

Each tile is found as a bright blob on the darker table, straightened with its
minimum-area rectangle and turned upright: the printed number is at the top
and the embossed seal at the bottom, so a 6 and an upside-down 9 cannot be
confused. The ink color is read from the tile; the number is NOT guessed here,
it comes from labels.csv (filled in by hand after looking at the contact sheets).

Writes, per tile:
  <out>/tiles/<photo>_<k>.png   RGBA cut-out, upright, alpha = tile shape
  <out>/tiles.csv               photo, k, box in the photo, angle, upside_down,
                                auto ink color, size
  <out>/sheets/sheet_<n>.jpg    numbered contact sheets for labeling
Tiles touching the photo border (cut off) are skipped.

Needs numpy, pillow, scipy.
"""
from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageOps
from scipy import ndimage as ndi


def hsv(a: np.ndarray):
    mx = a.max(2)
    mn = a.min(2)
    d = mx - mn + 1e-6
    s = (mx - mn) / (mx + 1e-6)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    h = np.where(mx == r, ((g - b) / d) % 6, np.where(mx == g, (b - r) / d + 2, (r - g) / d + 4)) * 60
    return h, s, mx


def convex_hull(points: np.ndarray) -> np.ndarray:
    pts = sorted(map(tuple, points))
    if len(pts) <= 2:
        return np.array(pts, dtype=float)

    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    lower, upper = [], []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    for p in reversed(pts):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    return np.array(lower[:-1] + upper[:-1], dtype=float)


def min_area_rect(points: np.ndarray):
    """Return (corners 4x2 in order, width, height, angle) of the smallest rectangle."""
    hull = convex_hull(points)
    best = None
    for i in range(len(hull)):
        e = hull[(i + 1) % len(hull)] - hull[i]
        n = np.hypot(*e)
        if n == 0:
            continue
        u = e / n
        v = np.array([-u[1], u[0]])
        pu = hull @ u
        pv = hull @ v
        area = (pu.max() - pu.min()) * (pv.max() - pv.min())
        if best is None or area < best[0]:
            best = (area, u, v, pu.min(), pu.max(), pv.min(), pv.max())
    _, u, v, a0, a1, b0, b1 = best
    corners = np.array([u * a0 + v * b0, u * a1 + v * b0, u * a1 + v * b1, u * a0 + v * b1])
    return corners, a1 - a0, b1 - b0, math.degrees(math.atan2(u[1], u[0]))


def tile_mask(rgb: np.ndarray) -> np.ndarray:
    h, s, v = hsv(rgb)
    # Cream tile face: bright, little saturation, red ~ green (excludes the pink box).
    # Glare on the gray table is bright too, but neutral or bluish; the face is cream (R > B).
    sm = ndi.uniform_filter(rgb, size=(5, 5, 1))
    warm = (sm[..., 0] - sm[..., 2]) > 0.02
    face = (v > 0.55) & (s < 0.35) & (np.abs(rgb[..., 0] - rgb[..., 1]) < 0.08) & warm
    face = ndi.binary_opening(face, iterations=2)
    face = ndi.binary_closing(face, iterations=3)
    return ndi.binary_fill_holes(face)


def extract(photo: Path, out: Path, rows: list, canon_short: int = 200):
    img = ImageOps.exif_transpose(Image.open(photo)).convert("RGB")
    rgb = np.asarray(img).astype(np.float32) / 255
    H, W = rgb.shape[:2]
    mask = tile_mask(rgb)
    lab, n = ndi.label(mask)
    if n == 0:
        return
    sizes = ndi.sum(mask, lab, range(1, n + 1))
    big = sizes[sizes > 0.0005 * H * W]
    med = np.median(big) if len(big) else 0
    k = 0
    for i, sl in enumerate(ndi.find_objects(lab), start=1):
        area = sizes[i - 1]
        if area < 0.5 * med or area > 1.6 * med:
            continue
        ys, xs = sl
        if ys.start <= 1 or xs.start <= 1 or ys.stop >= H - 1 or xs.stop >= W - 1:
            continue  # cut off by the photo border
        comp = lab[sl] == i
        yy, xx = np.nonzero(comp)
        pts = np.stack([xx + xs.start, yy + ys.start], 1).astype(float)
        edge = comp & ~ndi.binary_erosion(comp)
        ey, ex = np.nonzero(edge)
        corners, w, h, ang = min_area_rect(np.stack([ex + xs.start, ey + ys.start], 1).astype(float))
        if area / (w * h) < 0.82:
            continue  # not rectangular: two touching tiles or something else
        long_, short = max(w, h), min(w, h)
        if not 1.2 < long_ / short < 1.7:
            continue
        # Order corners so that the output is portrait: top-left, bottom-left, bottom-right, top-right
        c = corners
        if w > h:  # first edge (c0->c1) is the long side; make it vertical
            quad = [c[0], c[1], c[2], c[3]]  # TL, BL, BR, TR along the long side
        else:
            quad = [c[1], c[2], c[3], c[0]]
        tl, bl, br, tr = quad
        d1, d2 = bl - tl, tr - tl
        if d1[0] * d2[1] - d1[1] * d2[0] > 0:  # mirrored order: swap the two sides
            quad = [tr, br, bl, tl]
        pad = 0.06
        ctr = np.mean(quad, 0)
        quad = [ctr + (q - ctr) * (1 + pad) for q in quad]
        out_w = canon_short
        out_h = int(round(canon_short * long_ / short))
        flat = [coord for q in quad for coord in q]
        crop = img.transform((out_w, out_h), Image.Transform.QUAD, flat, Image.Resampling.BICUBIC)
        mimg = Image.fromarray((mask & (lab == i)).astype(np.uint8) * 255)
        mcrop = mimg.transform((out_w, out_h), Image.Transform.QUAD, flat, Image.Resampling.BILINEAR)
        a = np.asarray(crop).astype(np.float32) / 255
        m = np.asarray(mcrop) > 127
        m = ndi.binary_erosion(m, iterations=1)
        # Upright: the ink (number) sits in the top half, the seal in the bottom half.
        inner = ndi.binary_erosion(m, iterations=6)
        ink = ink_pixels(a, inner)
        iy, ix = np.nonzero(ink)
        upside = bool(len(iy) and iy.mean() > out_h / 2)
        if upside:
            crop = crop.rotate(180)
            mcrop = mcrop.rotate(180)
            a = a[::-1, ::-1]
            m = m[::-1, ::-1]
            ink = ink[::-1, ::-1]
        color = ink_color(a, ink)
        # Alpha: the straightened rectangle with rounded corners, cut back where the
        # blob is missing (a chipped corner); this drops stray table pixels on the edge.
        mx_ = (1 - 1 / (1 + pad)) / 2
        rr = Image.new("L", (out_w, out_h), 0)
        ImageDraw.Draw(rr).rounded_rectangle(
            [mx_ * out_w + 1, mx_ * out_h + 1, out_w * (1 - mx_) - 2, out_h * (1 - mx_) - 2],
            radius=0.07 * out_w, fill=255)
        keep = (np.asarray(rr) > 0) & ndi.binary_dilation(m, iterations=3)
        alpha = Image.fromarray((keep * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.8))
        rgba = crop.copy()
        rgba.putalpha(alpha)
        name = f"{photo.stem}_{k:02d}"
        rgba.save(out / "tiles" / f"{name}.png")
        x0, y0 = pts.min(0)
        x1, y1 = pts.max(0)
        rows.append(dict(tile=name, photo=photo.name, x0=int(x0), y0=int(y0), x1=int(x1), y1=int(y1),
                         angle=round(ang, 1), upside_down=int(upside), auto_color=color,
                         short_px=int(short), long_px=int(long_)))
        k += 1


def ink_pixels(a: np.ndarray, inner: np.ndarray) -> np.ndarray:
    """Pixels whose color is far from the tile face's own (median) color."""
    face = np.median(a[inner], 0)
    dist = np.sqrt(((a - face) ** 2).sum(2))
    return inner & (dist > 0.22)


def ink_color(a: np.ndarray, ink: np.ndarray) -> str:
    if ink.sum() < 30:
        return "?"
    r, g, b = np.median(a[ink], 0)
    if max(r, g, b) < 0.4 and max(r, g, b) - min(r, g, b) < 0.15:
        return "Black"
    if b > r:
        return "Blue"
    if g < 0.45 * r:
        return "Red"
    return "Orange"


def sheets(out: Path, rows: list, per: int = 30):
    files = [out / "tiles" / f"{r['tile']}.png" for r in rows]
    cw, ch = 150, 230
    cols = 10
    (out / "sheets").mkdir(exist_ok=True)
    for sidx in range(0, len(files), per):
        chunk = list(enumerate(files[sidx:sidx + per], start=sidx))
        nrows = math.ceil(len(chunk) / cols)
        sheet = Image.new("RGB", (cols * cw, nrows * ch), (60, 60, 60))
        d = ImageDraw.Draw(sheet)
        for j, (idx, f) in enumerate(chunk):
            t = Image.open(f).convert("RGBA")
            t.thumbnail((cw - 10, ch - 30))
            x, y = (j % cols) * cw, (j // cols) * ch
            sheet.paste(t, (x + 5, y + 25), t)
            d.text((x + 5, y + 5), f"{idx} {rows[idx]['auto_color']}", fill=(255, 255, 0))
        sheet.save(out / "sheets" / f"sheet_{sidx // per:02d}.jpg", quality=90)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--photos", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    (args.out / "tiles").mkdir(parents=True, exist_ok=True)
    rows: list = []
    for p in sorted(args.photos.glob("*")):
        if p.suffix.lower() in (".jpg", ".jpeg", ".png"):
            before = len(rows)
            extract(p, args.out, rows)
            print(f"{p.name}: {len(rows) - before} tiles")
    with open(args.out / "tiles.csv", "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    sheets(args.out, rows)
    print("total", len(rows))


if __name__ == "__main__":
    main()
