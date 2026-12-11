# Synthetic training photos from our own tiles

Made on 2026-12-11 from 13 photos of our tiles taken on 2026-12-10
(IMG_4781 to IMG_4793; the photos themselves are not in the repo).
All commands below run from the repo root, in PowerShell or bash.

## What is here

| Path | What |
| --- | --- |
| `generate_scenes.py` | composes synthetic board, rack and scattered-tile photos and writes YOLO labels and classifier crops |
| `add_crops.py` | copies `datasets/tiles_cls_v2` to `datasets/tiles_cls_v3` and adds the synthetic crops to its train split |
| `merge_sets.py` | merges the outputs of several generator runs (e.g. run in parallel with different seeds) |
| `extract_tiles.py` | cuts each whole tile out of new photos, straightened and upright (number on top, seal below) |
| `review_sheet.py` | one row per class of all cut-outs, to check the labels by eye |
| `extracted/` | the 148 cut-outs (`tiles/`), `labels.csv` (labeled by hand, one cut tile marked `DROP`), `review_by_class.jpg` |
| `data.yaml` | the 53 class names in the classifier's order |

The scripts need numpy, pillow and scipy (`pip install scipy`; ultralytics
already brings the other two). Generating takes about 5 seconds per image.

## The real tiles we have

148 cut-outs of 27 of the 52 tiles. Missing: Black 1 3 5 7 9 10 13, Blue 4 5 7 9,
Orange 3 4 9 11 12, Red 1 4 5 6 7 8 9 11 13, and both jokers.
`--recolor` repaints the ink of a real tile of the same number to make 21 of
them (marked `recolored=1` in `manifest.csv`, magenta boxes in `preview/`).
**No tile with a 9 and no joker exists in any color, so Black9, Blue9,
Orange9, Red9 and Joker get no synthetic data. They need new photos.**
"Orange" is the yellow tiles.

## 1. Make 300 photos

```powershell
python synthetic/generate_scenes.py --tiles synthetic/extracted --out datasets/synthetic_own --num-images 300 --seed 1 --recolor
```

Check `datasets/synthetic_own/report.txt` and the images in
`datasets/synthetic_own/preview/` (boxes drawn, magenta = recolored tile).
If the 13 original photos are on the machine, add
`--table-photos <their folder>` to also use their table as background.

To go faster, run three at once with different seeds and merge them:

```powershell
python synthetic/generate_scenes.py --tiles synthetic/extracted --out datasets/syn_a --num-images 100 --seed 1 --recolor
python synthetic/generate_scenes.py --tiles synthetic/extracted --out datasets/syn_b --num-images 100 --seed 2 --recolor
python synthetic/generate_scenes.py --tiles synthetic/extracted --out datasets/syn_c --num-images 100 --seed 3 --recolor
python synthetic/merge_sets.py --out datasets/synthetic_own datasets/syn_a datasets/syn_b datasets/syn_c
```

## 2. Detector

Adds the synthetic photos to the current detector's data (`datasets/tiles_det_v2`,
which holds the corrected hard photos) and fine-tunes the shipped detector:

```powershell
python tools/make_detector_v2_dataset.py --base datasets/tiles_det_v2 --corrected datasets/synthetic_own/detector --out datasets/tiles_det_v3 --repeat 1
python tools/train_detector_v2.py --weights detect/best.pt --data datasets/tiles_det_v3/data.yaml --output runs/rummikub_det_v3 --device 0 --epochs 40
```

If `datasets/tiles_det_v2` is missing, build it first with
`python tools/make_detector_v2_dataset.py` (TRAINING.md).

## 3. Classifier

```powershell
python synthetic/add_crops.py --base datasets/tiles_cls_v2 --synthetic datasets/synthetic_own --out datasets/tiles_cls_v3
python tools/train_classifier_v2.py --weights classify_v2/best.pt --data datasets/tiles_cls_v3 --output runs/rummikub_v3 --device 0
```

Both training scripts write only under `--output`; `detect/best.pt` and
`classify_v2/best.pt` stay as they are until a new model is shown to be better.

## Keep the test honest

Synthetic images, and the 13 source photos they were cut from, go into
training only. Never put them in `val`, `datasets/own_test` or any set used
to choose weights: the tiles in them are the same physical tiles under the
same light. Judge every new model on new real photos only
(`tools/evaluate_e2e.py`, EVALUATION.md).

## Make more from new photos

Photograph tiles lying apart on a darker table, then:

```powershell
python synthetic/extract_tiles.py --photos <new photos> --out datasets/extracted_new
# copy tiles.csv to labels.csv, add a label column (a class name, or DROP), then check it:
python synthetic/review_sheet.py datasets/extracted_new datasets/extracted_new/review_by_class.jpg
```

Merge its rows and `tiles/` into `synthetic/extracted`, or point `--tiles` at it.
