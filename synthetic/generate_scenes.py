#!/usr/bin/env python3
"""Synthetic Rummikub scenes from cut-out photos of your own tiles.

Input is the folder written by extract_tiles.py (tiles/*.png upright RGBA
cut-outs + labels.csv with one class per cut-out; rows labeled DROP are
skipped). Each image is one of three scene kinds:

  board    melds of 3-6 tiles touching side by side, rows roughly parallel,
           plus a few loose tiles; legal runs/groups where the tiles allow it
  rack     two shelves of upright tiles touching, on a drawn rack
  scatter  loose tiles at any angle, some overlapping, like the real photos

Then the whole frame gets a camera tilt (perspective), lighting gradient,
cast shadow, glare, blur, noise and JPEG compression. Colors are never
hue-shifted: the ink color is part of the label. Some tiles are upside down.

Optional --recolor makes the missing color of a number by repainting the ink
of a real tile of that number (e.g. Black7 from Orange7). Recolored tiles are
marked in manifest.csv; numbers that exist in no color (and jokers) cannot be
made this way.

Output (YOLO, class names in the classifier's order):
  <out>/data.yaml                 53 names
  <out>/train/images/*.jpg
  <out>/train/labels/*.txt        53-class boxes  -> make_classifier_dataset.py --source <out>/train --classes <out>/data.yaml
  <out>/detector/train/images     (hard links to the same images)
  <out>/detector/train/labels     one-class boxes -> make_detector_v2_dataset.py --corrected <out>/detector
  <out>/crops/<Class>/syn_*.jpg   224x224 classifier crops, backend geometry, fully visible tiles only
  <out>/manifest.csv              one row per labeled tile
  <out>/report.txt                counts per class
  <out>/preview/*.jpg             a few images with boxes drawn, to check

Needs numpy, pillow, scipy.  Example:
  python synthetic/generate_scenes.py --tiles synthetic/extracted --out datasets/synthetic_own --num-images 300 --seed 1 --recolor
"""
from __future__ import annotations

import argparse
import csv
import math
import os
import random
import re
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage as ndi

COLORS = ("Black", "Blue", "Orange", "Red")
NAMES = sorted([f"{c}{n}" for c in COLORS for n in range(1, 14)] + ["Joker"])  # classifier order
CLS_SIZE = 224
MARGIN = 0.05  # per side, as tools/tile_crops.py


# ----------------------------------------------------------------- tiles
class TileBank:
    def __init__(self, folder: Path, recolor: bool, rng: random.Random):
        self.rng = rng
        self.by_class: dict[str, list[tuple[Image.Image, str]]] = defaultdict(list)
        for row in csv.DictReader(open(folder / "labels.csv")):
            if row["label"] == "DROP":
                continue
            im = Image.open(folder / "tiles" / f"{row['tile']}.png").convert("RGBA")
            self.by_class[row["label"]].append((im, row["tile"]))
        self.real = sorted(self.by_class)
        self.ink_ref = self._ink_reference()
        self.recolored: set[str] = set()
        if recolor:
            for c in COLORS:
                for n in range(1, 14):
                    name = f"{c}{n}"
                    if name in self.by_class:
                        continue
                    for src in COLORS:
                        if f"{src}{n}" not in self.real:
                            continue
                        for im, tid in list(self.by_class[f"{src}{n}"]):
                            out = recolor_tile(im, src, c, self.ink_ref)
                            if out is not None:
                                self.by_class[name].append((out, f"{tid}>{c}"))
                    if self.by_class.get(name):
                        self.recolored.add(name)
        self.classes = sorted(self.by_class)

    def _ink_reference(self):
        ref = {}
        for c in COLORS:
            px = []
            for name, items in self.by_class.items():
                if not name.startswith(c):
                    continue
                for im, _ in items:
                    a = np.asarray(im).astype(np.float32) / 255
                    ink, _w = ink_masks(a)
                    if ink.sum() > 50:
                        px.append(np.median(a[..., :3][ink], 0))
            ref[c] = np.median(px, 0) if px else None
        return ref

    def pick(self, name: str):
        return self.rng.choice(self.by_class[name])


def ink_masks(a: np.ndarray):
    """Hard ink mask and a soft 0-1 weight (anti-aliased edges) on an RGBA tile."""
    rgb, alpha = a[..., :3], a[..., 3] > 0.5
    inner = ndi.binary_erosion(alpha, iterations=6)
    if inner.sum() < 100:
        return inner, inner.astype(np.float32)
    face = np.median(rgb[inner], 0)
    dist = np.sqrt(((rgb - face) ** 2).sum(2))
    hard = ndi.binary_erosion(alpha, iterations=14) & (dist > 0.22)  # keep clear of the side faces
    hard[int(0.56 * hard.shape[0]):] = False  # the number is in the top half; the seal below
    lab, n = ndi.label(hard)
    if n:
        sizes = ndi.sum(hard, lab, range(1, n + 1))
        hard = np.isin(lab, 1 + np.nonzero(sizes >= 0.03 * sizes.sum())[0])
    # Soft edge only right around the printed ink, so the embossed seal is never touched.
    near = ndi.binary_dilation(ndi.binary_opening(hard, iterations=1), iterations=3)
    soft = np.clip((dist - 0.07) / 0.15, 0, 1) * near
    return hard, soft


def recolor_tile(im: Image.Image, src: str, dst: str, ref) -> Image.Image | None:
    if ref.get(src) is None or ref.get(dst) is None:
        return None
    a = np.asarray(im).astype(np.float32) / 255
    rgb = a[..., :3].copy()
    hard, soft = ink_masks(a)
    if hard.sum() < 40:
        return None
    lum = rgb.mean(2)
    src_l = max(float(np.median(lum[hard])), 0.05)
    shade = np.clip(lum / src_l, 0.4, 2.5)[..., None]
    if src == "Black":  # black ink: keep only its highlights as shading
        shade = np.clip(1 + (lum[..., None] - src_l) * 1.2, 0.6, 1.6)
    target = np.clip(ref[dst][None, None, :] * shade, 0, 1)
    if dst == "Black":
        target = np.clip(ref[dst][None, None, :] + np.clip(lum - src_l, 0, 1)[..., None] * 0.8, 0, 1)
    w = soft[..., None]  # edge pixels are part ink, part face: blend by that share
    out = rgb * (1 - w) + target * w
    res = np.concatenate([out, a[..., 3:4]], 2)
    return Image.fromarray((np.clip(res, 0, 1) * 255).astype(np.uint8), "RGBA")


def legal_meld(bank: TileBank, rng: random.Random, n: int) -> list[str] | None:
    have = set(bank.classes)
    for _ in range(30):
        if rng.random() < 0.6:  # run: one color, consecutive numbers
            c = rng.choice(COLORS)
            start = rng.randint(1, 14 - n)
            meld = [f"{c}{k}" for k in range(start, start + n)]
        else:  # group: one number, different colors
            num = rng.randint(1, 13)
            cols = rng.sample(COLORS, min(n, 4))
            meld = [f"{c}{num}" for c in cols]
        if all(m in have for m in meld):
            return meld
    return None


# ----------------------------------------------------------- backgrounds
def fractal_noise(h, w, rng: np.random.Generator, octaves=5, base=4):
    out = np.zeros((h, w), np.float32)
    amp, total = 1.0, 0.0
    for o in range(octaves):
        s = base * 2 ** o
        small = rng.random((max(2, h * s // max(h, w)), max(2, w * s // max(h, w)))).astype(np.float32)
        layer = np.asarray(Image.fromarray(small).resize((w, h), Image.Resampling.BICUBIC))
        out += amp * layer
        total += amp
        amp *= 0.55
    out /= total
    return (out - out.min()) / (np.ptp(out) + 1e-6)


def background(h, w, rng: random.Random, nrng: np.random.Generator, table_photos: list[Image.Image]):
    kinds, weights = ["photo", "stone", "wood", "felt", "plain", "cloth"], [3, 3, 3, 2, 2, 1]
    if not table_photos:
        kinds, weights = kinds[1:], weights[1:]
    kind = rng.choices(kinds, weights)[0]
    if kind == "photo" and table_photos:
        ph = rng.choice(table_photos)
        s = rng.uniform(0.45, 0.8)
        cw, ch = int(ph.width * s), int(ph.height * s)
        x, y = rng.randint(0, ph.width - cw), rng.randint(0, ph.height - ch)
        img = ph.crop((x, y, x + cw, y + ch)).resize((w, h), Image.Resampling.BICUBIC)
        if rng.random() < 0.5:
            img = img.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        return np.asarray(img).astype(np.float32) / 255, kind
    if kind == "stone":
        base = np.array(rng.choice([(0.35, 0.35, 0.36), (0.55, 0.53, 0.5), (0.8, 0.79, 0.76),
                                    (0.2, 0.2, 0.21), (0.62, 0.58, 0.52), (0.9, 0.9, 0.9)]))
        n = fractal_noise(h, w, nrng, 6, 8) - 0.5
        speck = (nrng.random((h, w)) - 0.5) * 0.12
        img = base + (n * 0.18 + speck)[..., None]
    elif kind == "wood":
        light = np.array(rng.choice([(0.72, 0.55, 0.38), (0.55, 0.38, 0.24), (0.82, 0.68, 0.5),
                                     (0.4, 0.27, 0.17), (0.88, 0.8, 0.68)]))
        dark = light * rng.uniform(0.6, 0.8)
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        ang = rng.uniform(0, math.pi)
        u = xx * math.cos(ang) + yy * math.sin(ang)
        warp = fractal_noise(h, w, nrng, 4, 3) * rng.uniform(20, 60)
        rings = (np.sin((u + warp) / rng.uniform(6, 18)) + 1) / 2
        grain = fractal_noise(h, w, nrng, 6, 32)
        t = np.clip(rings * 0.6 + grain * 0.4, 0, 1)[..., None]
        img = dark * t + light * (1 - t)
        if rng.random() < 0.5:  # planks
            pw = rng.randint(w // 6, w // 2)
            seams = (np.abs(((u % pw) - 2)) < 2)
            img = np.where(seams[..., None], img * 0.6, img)
    elif kind == "felt":
        base = np.array(rng.choice([(0.1, 0.4, 0.2), (0.12, 0.25, 0.45), (0.45, 0.1, 0.12),
                                    (0.3, 0.3, 0.3), (0.15, 0.15, 0.17)]))
        n = fractal_noise(h, w, nrng, 6, 16) - 0.5
        img = base + (n * 0.08 + (nrng.random((h, w)) - 0.5) * 0.06)[..., None]
    elif kind == "cloth":
        c1 = np.array(rng.choice([(0.75, 0.15, 0.15), (0.2, 0.3, 0.6), (0.3, 0.5, 0.3)]))
        c2 = np.array((0.92, 0.92, 0.9))
        p = rng.randint(30, 90)
        yy, xx = np.mgrid[0:h, 0:w]
        check = (((xx // p) + (yy // p)) % 2).astype(np.float32)
        stripes = ((xx // p) % 2) * 0.5 + ((yy // p) % 2) * 0.5
        t = (check if rng.random() < 0.5 else stripes)[..., None]
        img = c1 * t + c2 * (1 - t) + (nrng.random((h, w, 1)) - 0.5) * 0.05
    else:  # plain, includes white and cream tables (hard: low contrast)
        base = np.array(rng.choice([(0.95, 0.95, 0.94), (0.88, 0.85, 0.78), (0.1, 0.1, 0.1),
                                    (0.6, 0.62, 0.65), (0.3, 0.22, 0.18), (0.2, 0.25, 0.32)]))
        img = base + ((fractal_noise(h, w, nrng, 3, 2) - 0.5) * 0.08)[..., None]
    return np.clip(img, 0, 1).astype(np.float32), kind


def table_patches(photos: list[Path]) -> list[Image.Image]:
    """The real table of the source photos, tiles painted out with the surrounding table."""
    import sys
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import extract_tiles as et  # same folder
    out = []
    for p in photos:
        img = Image.open(p).convert("RGB")
        a = np.asarray(img).astype(np.float32) / 255
        m = ndi.binary_dilation(et.tile_mask(a), iterations=10)
        keep = (~m).astype(np.float32)
        num = ndi.gaussian_filter(a * keep[..., None], (40, 40, 0))
        den = ndi.gaussian_filter(keep, 40)[..., None] + 1e-4
        fill = num / den
        # Fine table texture copied from tile-free places elsewhere in the same photo.
        hp = a - ndi.gaussian_filter(a, (3, 3, 0))
        tex = np.zeros_like(a)
        todo = m.copy()
        for dy, dx in ((311, 0), (0, 347), (-293, 0), (0, -331), (419, 401), (-401, -419), (523, -509)):
            ok = todo & np.roll(keep > 0, (dy, dx), (0, 1))
            tex[ok] = np.roll(hp, (dy, dx), (0, 1))[ok]
            todo &= ~ok
        sd = hp[keep > 0].std()
        tex[todo] = np.random.default_rng(0).normal(0, sd, (int(todo.sum()), 3))
        a2 = np.where(m[..., None], np.clip(fill + tex, 0, 1), a)
        out.append(Image.fromarray((a2 * 255).astype(np.uint8)))
    return out


# --------------------------------------------------------------- compose
class Canvas:
    def __init__(self, bg: np.ndarray):
        self.img = bg.copy()
        h, w = bg.shape[:2]
        self.ids = np.zeros((h, w), np.int32)
        self.occ = np.zeros((h // 4 + 1, w // 4 + 1), bool)
        self.full_area: dict[int, int] = {}
        self.meta: dict[int, dict] = {}

    def free(self, poly: np.ndarray) -> bool:
        m = poly_mask(self.occ.shape, poly / 4)
        return not (m & self.occ).any()

    def reserve(self, poly: np.ndarray):
        self.occ |= poly_mask(self.occ.shape, poly / 4)


def poly_mask(shape, poly) -> np.ndarray:
    im = Image.new("L", (shape[1], shape[0]), 0)
    ImageDraw.Draw(im).polygon([tuple(p) for p in poly], fill=1)
    return np.asarray(im).astype(bool)


def rect_poly(cx, cy, w, h, ang_deg):
    a = math.radians(ang_deg)
    ca, sa = math.cos(a), math.sin(a)
    pts = np.array([[-w / 2, -h / 2], [w / 2, -h / 2], [w / 2, h / 2], [-w / 2, h / 2]])
    rot = np.array([[ca, -sa], [sa, ca]])  # PIL rotates counter-clockwise on screen (y down)
    return pts @ rot + [cx, cy]


def paste_tile(cv: Canvas, tile: Image.Image, cx, cy, short, ang, tid: int, meta: dict,
               rng: random.Random, light_dir, upright_on_rack=False):
    aspect = tile.height / tile.width
    t = tile.resize((max(4, int(short)), max(6, int(short * aspect))), Image.Resampling.LANCZOS)
    a = np.asarray(t).astype(np.float32) / 255
    rgb = a[..., :3] * rng.uniform(0.9, 1.08)  # same factor on all channels: no hue change
    t = Image.fromarray((np.clip(np.concatenate([rgb, a[..., 3:]], 2), 0, 1) * 255).astype(np.uint8), "RGBA")
    t = t.rotate(ang, resample=Image.Resampling.BICUBIC, expand=True)
    ta = np.asarray(t).astype(np.float32) / 255
    al = ta[..., 3]
    th, tw = al.shape
    x0, y0 = int(round(cx - tw / 2)), int(round(cy - th / 2))
    H, W = cv.ids.shape
    sx0, sy0 = max(0, x0), max(0, y0)
    sx1, sy1 = min(W, x0 + tw), min(H, y0 + th)
    if sx1 <= sx0 or sy1 <= sy0:
        return
    tx0, ty0 = sx0 - x0, sy0 - y0
    tx1, ty1 = tx0 + (sx1 - sx0), ty0 + (sy1 - sy0)
    region = cv.img[sy0:sy1, sx0:sx1]
    # Drop shadow and the tile's side face, offset away from the light.
    dx, dy = light_dir
    thick = short * rng.uniform(0.05, 0.1)
    sh = ndi.gaussian_filter(al, short * 0.06)
    shs = ndi.shift(sh, (dy * thick * 1.6, dx * thick * 1.6), order=1)
    region *= 1 - 0.45 * shs[ty0:ty1, tx0:tx1, None]
    side = ndi.shift(al, (dy * thick, dx * thick), order=1)
    face = np.median(ta[..., :3][al > 0.9], 0) if (al > 0.9).any() else np.array([0.85, 0.83, 0.75])
    sa = side[ty0:ty1, tx0:tx1, None]
    region[:] = region * (1 - sa) + face * 0.72 * sa
    aa = al[ty0:ty1, tx0:tx1, None]
    region[:] = region * (1 - aa) + ta[ty0:ty1, tx0:tx1, :3] * aa
    solid = al[ty0:ty1, tx0:tx1] > 0.5
    cv.ids[sy0:sy1, sx0:sx1][solid] = tid
    cv.full_area[tid] = int((al > 0.5).sum())
    cv.meta[tid] = meta


def place_row(cv: Canvas, bank, classes, short, aspect, row_ang, rng, light_dir, next_id, flip):
    n = len(classes)
    gap = 0 if rng.random() < 0.75 else rng.uniform(0.005, 0.04)
    step = short * (1 + gap)
    length = step * n
    H, W = cv.ids.shape
    for _ in range(40):
        cx = rng.uniform(length / 2 + 10, W - length / 2 - 10) if W > length + 20 else W / 2
        cy = rng.uniform(short * aspect, H - short * aspect)
        poly = rect_poly(cx, cy, length + short * 0.3, short * aspect * 1.15, row_ang)
        if cv.free(poly):
            break
    else:
        return next_id
    cv.reserve(poly)
    a = math.radians(row_ang)
    ux, uy = math.cos(a), -math.sin(a)  # along the row on screen for a CCW rotation
    for k, name in enumerate(classes):
        off = (k - (n - 1) / 2) * step
        tile, src = bank.pick(name)
        single_flip = rng.random() < 0.05
        ang = row_ang + rng.uniform(-1.5, 1.5) + (180 if flip != single_flip else 0)
        jx, jy = rng.uniform(-0.02, 0.02) * short, rng.uniform(-0.03, 0.03) * short
        paste_tile(cv, tile, cx + ux * off + jx, cy + uy * off + jy, short * rng.uniform(0.98, 1.02),
                   ang, next_id, dict(cls=name, src=src, upside_down=int(flip != single_flip),
                                      recolored=int(name in bank.recolored)), rng, light_dir)
        next_id += 1
    return next_id


def choose_classes(bank, rng, counts: Counter, n):
    w = [1.0 / (1 + counts[c]) ** 1.5 for c in bank.classes]
    return rng.choices(bank.classes, w, k=n)


def scene_board(cv, bank, rng, counts, light_dir):
    H, W = cv.ids.shape
    short = min(H, W) * rng.uniform(0.04, 0.085)
    aspect = 1.45
    base_ang = rng.uniform(0, 360)
    nid = 1
    for _ in range(rng.randint(3, 10)):
        n = rng.randint(3, 6)
        meld = legal_meld(bank, rng, n) if rng.random() < 0.45 else None
        meld = meld or choose_classes(bank, rng, counts, n)
        nid = place_row(cv, bank, meld, short, aspect, base_ang + rng.uniform(-8, 8), rng, light_dir,
                        nid, flip=rng.random() < 0.15)
    for name in choose_classes(bank, rng, counts, rng.randint(0, 5)):
        nid = place_row(cv, bank, [name], short, aspect, rng.uniform(0, 360), rng, light_dir, nid, False)


def scene_scatter(cv, bank, rng, counts, light_dir):
    H, W = cv.ids.shape
    short = min(H, W) * rng.uniform(0.05, 0.12)
    nid = 1
    for name in choose_classes(bank, rng, counts, rng.randint(5, 22)):
        tile, src = bank.pick(name)
        for _ in range(30):
            cx, cy = rng.uniform(short, W - short), rng.uniform(short, H - short)
            ang = rng.uniform(0, 360)
            poly = rect_poly(cx, cy, short * 1.05, short * 1.5, ang)
            if rng.random() < 0.12 or cv.free(poly):  # a few may overlap others
                break
        else:
            continue
        cv.reserve(poly)
        upside = 90 < (ang % 360) < 270
        paste_tile(cv, tile, cx, cy, short, ang, nid,
                   dict(cls=name, src=src, upside_down=int(upside), recolored=int(name in bank.recolored)),
                   rng, light_dir)
        nid += 1


def scene_rack(cv, bank, rng, counts, light_dir):
    H, W = cv.ids.shape
    rack_w = W * rng.uniform(0.75, 0.97)
    short = rack_w / rng.uniform(13, 18)
    th = short * 1.45
    shelf = th * rng.uniform(0.18, 0.28)
    rack_h = 2 * (th + shelf) + shelf * 0.5
    x0 = (W - rack_w) / 2 + rng.uniform(-0.03, 0.03) * W
    y0 = rng.uniform(0.05, max(0.06, 1 - rack_h / H - 0.05)) * H
    col = np.array(rng.choice([(0.12, 0.12, 0.13), (0.35, 0.22, 0.12), (0.1, 0.18, 0.35), (0.55, 0.4, 0.25)]))
    yy, xx = np.mgrid[0:H, 0:W]
    body = (xx >= x0) & (xx < x0 + rack_w) & (yy >= y0) & (yy < y0 + rack_h)
    grad = 0.8 + 0.4 * (yy - y0) / max(rack_h, 1)
    cv.img = np.where(body[..., None], np.clip(col * grad[..., None], 0, 1), cv.img)
    nid = 1
    for r in range(2):
        floor = y0 + (r + 1) * (th + shelf)
        lip = (xx >= x0) & (xx < x0 + rack_w) & (yy >= floor - shelf * 0.5) & (yy < floor)
        cv.img = np.where(lip[..., None], np.clip(col * 1.6 + 0.05, 0, 1), cv.img)
        n = rng.randint(4, int(rack_w // short) - 1)
        names = choose_classes(bank, rng, counts, n)
        if rng.random() < 0.4:
            meld = legal_meld(bank, rng, rng.randint(3, 5))
            if meld:
                names[: len(meld)] = meld
        startx = x0 + rng.uniform(0, max(0, rack_w - n * short * 1.02))
        x = startx + short / 2
        for name in names:
            if rng.random() < 0.15:
                x += short * rng.uniform(0.3, 1.2)  # a gap between groups
            if x + short / 2 > x0 + rack_w:
                break
            tile, src = bank.pick(name)
            flip = rng.random() < 0.08
            paste_tile(cv, tile, x, floor - shelf * 0.5 - th / 2, short, (180 if flip else 0) + rng.uniform(-2, 2),
                       nid, dict(cls=name, src=src, upside_down=int(flip), recolored=int(name in bank.recolored)),
                       rng, light_dir)
            nid += 1
            x += short * (1 + rng.uniform(0, 0.02))


def add_occluder(cv: Canvas, rng: random.Random):
    """A finger or a pen over part of the scene."""
    H, W = cv.ids.shape
    m = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(m)
    if rng.random() < 0.6:
        col = np.array(rng.choice([(0.86, 0.67, 0.55), (0.65, 0.45, 0.33), (0.45, 0.3, 0.22), (0.95, 0.8, 0.7)]))
        x, y = rng.uniform(0, W), rng.choice([0, H])
        tx, ty = rng.uniform(0.2, 0.8) * W, rng.uniform(0.2, 0.8) * H
        r = min(H, W) * rng.uniform(0.03, 0.06)
        d.line([(x, y), (tx, ty)], fill=255, width=int(2 * r))
        d.ellipse([tx - r, ty - r, tx + r, ty + r], fill=255)
    else:
        col = np.array(rng.choice([(0.1, 0.1, 0.4), (0.05, 0.05, 0.05), (0.8, 0.1, 0.1), (0.9, 0.9, 0.9)]))
        x1, y1 = rng.uniform(0, W), rng.uniform(0, H)
        ang = rng.uniform(0, math.pi)
        L = min(H, W) * rng.uniform(0.3, 0.6)
        d.line([(x1, y1), (x1 + L * math.cos(ang), y1 + L * math.sin(ang))], fill=255,
               width=int(min(H, W) * rng.uniform(0.012, 0.025)))
    a = np.asarray(m.filter(ImageFilter.GaussianBlur(2))).astype(np.float32) / 255
    shade = 0.85 + 0.15 * ndi.gaussian_filter(a, 6)
    cv.img = cv.img * (1 - a[..., None]) + (col * shade[..., None]) * a[..., None]
    cv.ids[a > 0.5] = 0


# ----------------------------------------------------------- camera
def homography(src, dst):
    A = []
    for (x, y), (u, v) in zip(src, dst):
        A.append([x, y, 1, 0, 0, 0, -u * x, -u * y])
        A.append([0, 0, 0, x, y, 1, -v * x, -v * y])
    return np.linalg.solve(np.array(A, float), np.array(dst, float).reshape(8))


def camera(img: np.ndarray, ids: np.ndarray, rng: random.Random, nrng: np.random.Generator, strength=0.12):
    H, W = ids.shape
    out_pts = [(0, 0), (W, 0), (W, H), (0, H)]
    j = lambda: rng.uniform(0, strength)
    in_pts = [(j() * W, j() * H), (W - j() * W, j() * H), (W - j() * W, H - j() * H), (j() * W, H - j() * H)]
    coeff = homography(out_pts, in_pts)  # output -> input, what PIL expects
    pim = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8))
    pim = pim.transform((W, H), Image.Transform.PERSPECTIVE, tuple(coeff), Image.Resampling.BICUBIC)
    pid = Image.fromarray(ids.astype(np.int32))
    pid = pid.transform((W, H), Image.Transform.PERSPECTIVE, tuple(coeff), Image.Resampling.NEAREST)
    img = np.asarray(pim).astype(np.float32) / 255
    ids = np.asarray(pid).astype(np.int32)
    # Light: gradient and vignette, a soft cast shadow, glare.
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    g = rng.uniform(-0.25, 0.15)
    ang = rng.uniform(0, 2 * math.pi)
    field = 1 + g * ((xx / W - 0.5) * math.cos(ang) + (yy / H - 0.5) * math.sin(ang)) * 2
    field *= 1 - rng.uniform(0, 0.25) * (((xx / W - 0.5) ** 2 + (yy / H - 0.5) ** 2) * 2)
    img = img * field[..., None]
    if rng.random() < 0.3:
        m = Image.new("L", (W, H), 0)
        cx, cy = rng.uniform(0, W), rng.uniform(0, H)
        r = rng.uniform(0.2, 0.5) * max(H, W)
        ImageDraw.Draw(m).ellipse([cx - r, cy - r * 0.6, cx + r, cy + r * 0.6], fill=255)
        m = np.asarray(m.filter(ImageFilter.GaussianBlur(rng.uniform(20, 60)))).astype(np.float32) / 255
        img = img * (1 - rng.uniform(0.2, 0.45) * m[..., None])
    for _ in range(rng.choices([0, 1, 2], [0.6, 0.3, 0.1])[0]):
        cx, cy = rng.uniform(0, W), rng.uniform(0, H)
        sx, sy = rng.uniform(0.04, 0.2) * W, rng.uniform(0.03, 0.15) * H
        blob = np.exp(-(((xx - cx) / sx) ** 2 + ((yy - cy) / sy) ** 2))
        img = img + rng.uniform(0.25, 0.7) * blob[..., None]  # white: lowers saturation, keeps hue
    b, c, gm = rng.uniform(0.8, 1.15), rng.uniform(0.85, 1.15), rng.uniform(0.85, 1.2)
    img = np.clip((img - 0.5) * c + 0.5, 0, 1) * b
    img = np.clip(img, 0, 1) ** gm
    if rng.random() < 0.5:
        s = rng.uniform(0.3, 1.6)
        img = ndi.gaussian_filter(img, (s, s, 0))
    elif rng.random() < 0.2:
        k = rng.randint(5, 13)
        ker = np.zeros((k, k), np.float32)
        a = rng.uniform(0, math.pi)
        for t in np.linspace(-1, 1, 3 * k):
            ker[int(round((k - 1) / 2 + t * (k - 1) / 2 * math.sin(a))),
                int(round((k - 1) / 2 + t * (k - 1) / 2 * math.cos(a)))] = 1
        ker /= ker.sum()
        img = np.stack([ndi.convolve(img[..., i], ker) for i in range(3)], 2)
    img = img + nrng.normal(0, rng.uniform(0, 0.025), img.shape).astype(np.float32)
    return np.clip(img, 0, 1), ids


# ------------------------------------------------------------------ main
def crop_view(img: Image.Image, box):
    x1, y1, x2, y2 = box
    dx, dy = (x2 - x1) * MARGIN, (y2 - y1) * MARGIN
    l, t = max(0, round(x1 - dx)), max(0, round(y1 - dy))
    r, b = min(img.width, round(x2 + dx)), min(img.height, round(y2 + dy))
    return img.crop((l, t, max(r, l + 1), max(b, t + 1))).resize((CLS_SIZE, CLS_SIZE), Image.Resampling.BILINEAR)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tiles", type=Path, required=True, help="folder from extract_tiles.py")
    ap.add_argument("--table-photos", type=Path, help="photos whose table is reused as background")
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--num-images", type=int, default=300)
    ap.add_argument("--size", type=int, default=1920, help="long side, the app sends 1920")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--recolor", action="store_true", help="repaint ink to make missing colors of a number")
    ap.add_argument("--mix", default="board:0.45,scatter:0.3,rack:0.25")
    ap.add_argument("--previews", type=int, default=12)
    args = ap.parse_args()

    rng = random.Random(args.seed)
    nrng = np.random.default_rng(args.seed)
    bank = TileBank(args.tiles, args.recolor, rng)
    photos = sorted(p for p in (args.table_photos or Path("/nonexistent")).glob("*") if p.suffix.lower() in (".jpg", ".jpeg", ".png")) if args.table_photos else []
    tables = table_patches(photos) if photos else []
    mix = {k: float(v) for k, v in (kv.split(":") for kv in args.mix.split(","))}

    out = args.out
    for d in ("train/images", "train/labels", "detector/train/images", "detector/train/labels", "preview"):
        (out / d).mkdir(parents=True, exist_ok=True)
    (out / "data.yaml").write_text("names:\n" + "".join(f"  {i}: {n}\n" for i, n in enumerate(NAMES)))
    (out / "detector" / "data.yaml").write_text("nc: 1\nnames: [tile]\n")
    index = {n: i for i, n in enumerate(NAMES)}
    counts, crops_n, kinds = Counter(), Counter(), Counter()
    rows = []
    for i in range(args.num_images):
        portrait = rng.random() < 0.45
        W, H = (args.size, args.size * 3 // 4)
        if portrait:
            W, H = H, W
        bg, bgk = background(H, W, rng, nrng, tables)
        cv = Canvas(bg)
        light = rng.choice([(1, 1), (-1, 1), (1, -1), (-1, -1), (0, 1), (1, 0)])
        light = (light[0] / math.hypot(*light), light[1] / math.hypot(*light))
        kind = rng.choices(list(mix), list(mix.values()))[0]
        {"board": scene_board, "scatter": scene_scatter, "rack": scene_rack}[kind](cv, bank, rng, counts, light)
        if rng.random() < 0.25:
            add_occluder(cv, rng)
        vis_pre = {t: int((cv.ids == t).sum()) / max(1, a) for t, a in cv.full_area.items()}
        img, ids = camera(cv.img, cv.ids, rng, nrng, 0.14 if kind != "rack" else 0.08)
        pim = Image.fromarray((img * 255).astype(np.uint8))
        if rng.random() < 0.2:
            f = rng.uniform(0.45, 0.8)
            pim = pim.resize((int(W * f), int(H * f)), Image.Resampling.BILINEAR).resize((W, H), Image.Resampling.BILINEAR)
        stem = f"syn_{args.seed}_{i:05d}"
        q = rng.randint(55, 95)
        pim.save(out / "train" / "images" / f"{stem}.jpg", quality=q)
        pim = Image.open(out / "train" / "images" / f"{stem}.jpg").convert("RGB")  # crops from the JPEG, like real
        objs = ndi.find_objects(ids)
        lines53, lines1, boxes = [], [], []
        for t, sl in enumerate(objs, start=1):
            if sl is None or t not in cv.meta:
                continue
            vis = vis_pre.get(t, 0)
            if vis < 0.35:
                continue  # mostly hidden: leave it unlabeled rather than guess
            ys, xs = sl
            x1, y1, x2, y2 = xs.start, ys.start, xs.stop, ys.stop
            if min(x2 - x1, y2 - y1) < 8:
                continue
            m = cv.meta[t]
            xc, yc, bw, bh = (x1 + x2) / 2 / W, (y1 + y2) / 2 / H, (x2 - x1) / W, (y2 - y1) / H
            lines53.append(f"{index[m['cls']]} {xc:.6f} {yc:.6f} {bw:.6f} {bh:.6f}")
            lines1.append(f"0 {xc:.6f} {yc:.6f} {bw:.6f} {bh:.6f}")
            counts[m["cls"]] += 1
            boxes.append((x1, y1, x2, y2, m["cls"], m["recolored"]))
            if vis >= 0.9:
                d = out / "crops" / m["cls"]
                d.mkdir(parents=True, exist_ok=True)
                crop_view(pim, (x1, y1, x2, y2)).save(d / f"{stem}_{t:03d}.jpg", quality=92)
                crops_n[m["cls"]] += 1
            rows.append(dict(image=stem, cls=m["cls"], source_tile=m["src"], recolored=m["recolored"],
                             upside_down=m["upside_down"], visible=round(vis, 2), scene=kind, background=bgk,
                             x1=x1, y1=y1, x2=x2, y2=y2))
        (out / "train" / "labels" / f"{stem}.txt").write_text("\n".join(lines53) + ("\n" if lines53 else ""))
        (out / "detector" / "train" / "labels" / f"{stem}.txt").write_text("\n".join(lines1) + ("\n" if lines1 else ""))
        link = out / "detector" / "train" / "images" / f"{stem}.jpg"
        if not link.exists():
            try:
                os.link(out / "train" / "images" / f"{stem}.jpg", link)
            except OSError:
                pim.save(link, quality=q)
        kinds[kind] += 1
        if i < args.previews:
            pv = pim.copy()
            d = ImageDraw.Draw(pv)
            for x1, y1, x2, y2, c, rc in boxes:
                col = (255, 0, 255) if rc else (0, 255, 0)
                d.rectangle([x1, y1, x2, y2], outline=col, width=3)
                d.rectangle([x1, y1 - 16, x1 + 8 * len(c) + 4, y1], fill=(0, 0, 0))
                d.text((x1 + 2, y1 - 15), c, fill=col)
            pv.thumbnail((1400, 1400))
            pv.save(out / "preview" / f"{stem}.jpg", quality=85)
        if (i + 1) % 25 == 0:
            print(f"{i + 1}/{args.num_images}", flush=True)

    with open(out / "manifest.csv", "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    real = set(bank.real)
    lines = [f"images: {args.num_images}  scenes: {dict(kinds)}  labeled tiles: {sum(counts.values())}",
             f"classes from real cut-outs: {len(real)}  recolored: {len(bank.recolored)}  "
             f"no source at all: {len([n for n in NAMES if n not in bank.by_class])}", "",
             f"{'class':10s} {'boxes':>6s} {'crops':>6s} {'cut-outs':>8s} source"]
    for n in NAMES:
        src = "real" if n in real else ("recolored" if n in bank.recolored else "NONE - needs photos")
        lines.append(f"{n:10s} {counts[n]:6d} {crops_n[n]:6d} {len(bank.by_class.get(n, [])):8d} {src}")
    (out / "report.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines[:3]))


if __name__ == "__main__":
    main()
