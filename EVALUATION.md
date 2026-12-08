# Evaluation

Section 1 gives the date of each of its measurements; sections 2 and 3 were
measured on 2026-10-29. All of them were taken with the code in this
repository, and the commands are given so every number can be reproduced.

## 1. Vision (two-stage detector + classifier)

**Not yet measured on our own tiles.** Every number in this section comes
from the 11 held-out photos of the tile set the models were trained on. The
graders will photograph our tiles. Our own test set (`datasets/own_test`, see
TRAINING.md §5) does not exist yet. Once it does, the main vision result is:

```powershell
python tools/evaluate_e2e.py --test datasets/own_test --detector <det.pt> --classifier <cls.pt> --device cpu
```

**Labels were cleaned on 2026-11-15.** 19 of the 55 labeled photos had the same
tile labeled two to four times (boxes overlapping with IoU > 0.5): 46 extra
boxes, 12 of them with a wrong class. Each extra box counted as a missed tile,
and a wrong one as a classification error. The extra boxes were removed, and
every removal is logged in `your_dataset/label_fixes.csv`. The labels from
before are kept in `your_dataset/labels_backup_before_dedup/`. All evaluators
and dataset builders now check for such boxes (`tools/label_checks.py`). Every
number below uses the cleaned labels. The earlier figures (0.932 tile
accuracy with 14 missed tiles; 0.888 in 1b) measured the labels, not the
models.

### 1a. End to end, as the app sees it (2026-11-15)

**Data.** The held-out split is by original photo (`datasets/tiles_det/split.txt`):
11 photos, 237 tiles. None of the four weight files trained on them. The v2
fine-tunes kept the same validation photos.

**Command** (repo root, CPU, Python 3.12.6, ultralytics 8.4.173, torch 2.14.1):

```powershell
python tools/evaluate_e2e.py --test <held-out copy> --detector detect/best.pt runs/detect_v2/best.pt `
  --classifier classify/best.pt classify_v2/best.pt --device cpu
```

`<held-out copy>` holds the 11 photos and labels in `board/images`,
`board/labels` and `data.yaml`. Each photo is prepared like the Flutter app
prepares it (longest side 1920 px). It then runs through the backend's crop
code with the app's thresholds: detector 0.35, `MIN_CLS_CONF` 0.35, and the
review outline below 0.6.

| Detector | Classifier | Tile accuracy | Exact photos | Missed | Wrong | Extra | Fixes / photo | Wrong tiles outlined |
|---|---|---|---|---|---|---|---|---|
| `detect` | `classify` | 233/237 = 0.983 | 8/11 | 0 | 4 | 0 | 0.36 | 2/4 |
| `detect` | `classify_v2` | 236/237 = **0.996** | **10/11** | 0 | 1 | 0 | **0.09** | 0/1 |
| `detect_v2` | `classify` | 230/237 = 0.970 | 6/11 | 2 | 5 | 1 | 0.73 | 1/6 |
| `detect_v2` | `classify_v2` | 234/237 = 0.987 | 8/11 | 2 | 1 | 1 | 0.36 | 0/2 |

*Missed* means the detector found no box. *Wrong* means the box got the wrong
class. *Extra* is a box on no tile that the app still shows. No tile fell below
`MIN_CLS_CONF`, so none came back "Unknown". *Fixes / photo* counts the
corrections the user must make. *Wrong tiles outlined* counts how many of the
wrong tiles on screen fell below the 0.6 review outline.

**Reading.**
- **The best pair is `detect` + `classify_v2`.** Its one error,
  Black7→Blue7 in IMG_4414, is probably a label error too. The ink is a pale
  blue, like this set's other blue tiles, and the same Black7/Blue7 slip was
  found and fixed on another photo. That label is unchanged until someone
  checks it. If it is wrong, this pair gets every tile right.
- **`detect` finds every tile.** It misses none and adds no extra box.
  `detect_v2` misses 2 tiles in IMG_4467 (Orange1 and Red4, at detector
  confidence 0.16 and 0.22) and adds a box in IMG_4466. It was fine-tuned for
  hard photos, which this set lacks, so the choice between the two detectors
  waits for our own test set.
- **Since 2026-12-08 the app ships `detect_v2`.** It did better than `detect`
  when we used the app on our own photos (not a measured run), so it was
  copied to `detect/best.pt`, the file `deploy.ps1` ships; v1 is kept as
  `detect/v1.pt`. The tables here still use the names `detect` (v1) and
  `detect_v2`.
- **Classifier v2 removes the digit errors of v1** (Red13→Red12, Blue6→Blue5,
  Blue8→Blue10). Adding the second tile set's look did not hurt the first.
- **The review outline works on v1's real errors.** The 0.6 outline caught 2 of
  v1's 4 wrong tiles, with confidences 0.58 and 0.51. It flagged no correct
  tile with v1, and 1 of 236 (0.4%) with v2. Its threshold still has to be set
  on our own tiles.
- **This set is used up.** It has almost no errors left to learn from: one
  wrong tile with the best pair. It cannot rank further changes; our own test
  set must.
- **"Ready to solve" is not reported.** That needs every tile right *and*
  every grouped set valid, and these photos show loose tiles, not legal boards.

### 1b. Detector and classifier separately (2026-11-15)

**Command** (repo root, CPU, ultralytics 8.4.173 / torch 2.14.1 for inference):

```bash
python tools/evaluate_pipeline.py --detector detect/best.pt --classifier classify/best.pt --device cpu
```

The script feeds the classifier exactly the crop the backend uses
(`tools/tile_crops.py`: tile box + 5% margin per side, 224×224). Unlike 1a, it
runs on the full-size photo (4032×3024) with a detector threshold of 0.25.

| Metric | Result |
|---|---|
| Detector recall @ IoU 0.50 | 237 / 237 = **1.000** |
| Classifier top-1 on matched tiles | 234 / 237 = **0.987** |
| Photos with every tile exactly right | 7 / 11 = **0.636** |
| Extra detections (box with no tile) | 1 |

**Confusions** (truth → predicted, once each): Black7→Blue7 (probably a label
error, see 1a), Blue6→Blue5, Blue8→Blue10. "Orange" is the dataset's name for
the app's YELLOW.

On 2026-10-29 the same command reported 223 / 251 = 0.888. Of the 28 errors,
14 were extra boxes for tiles that were already labeled, and most of the 14
"confusions" were label mistakes. They have been fixed since: the earlier
relabels and the duplicate boxes in `label_fixes.csv`. The full-size photo
here and the app-size photo in 1a agree within one tile (234 vs 233 with
`classify`).

**Backend check with a real photo.** The same weights, served by the backend's
local pipeline (`CLS_WEIGHTS` + `DETECTOR_WEIGHTS`). One held-out photo
(`IMG_4466`, 4032×3024) was posted to `/vision/workflow` as base64 JSON, the way
the web app sends it. Response: HTTP 200, 22 boxes. All 21 ground-truth tiles
came back with the correct label, plus 1 box labelled `Unknown`, which the app
drops.

### 1c. Whole-board photo, sliced detection (2026-11-26)

**Why.** On a photo of a whole board (81 tiles, 3808×2748), a tile's short side
is 2.8% of the photo's long side. In the detector's training photos it is 4.0%
at the smallest and 7.3% at the median, with at most 35 tiles per photo. The
detector then drew one box over two or three touching tiles (8-8-8, 9-9,
11-joker-11, 12-12, the 13s). A lower threshold, imgsz 1920, the full
resolution and `detect_v2` all gave the same boxes.

**Change.** `local_pipeline.detect_boxes` measures the tiles in a first pass
and, when they are small, detects again in overlapping windows sized so a
tile's short side is 8% of the window (the training scale); see the constants
there. The app sends board photos at up to 3200 px (`visionBoardMaxSide`)
instead of 1920. Rack photos are unchanged.

**Data.** One whole-board photo, taken from a player's seat, of a tile set
in no training set. We labeled it: 74 boxes from the new pipeline checked by eye
(2 classes corrected), plus 7 tiles it missed or merged, placed one neighbour
pitch from the adjacent tile of their set. Those 7 boxes are approximate, so
the score for them can only be too low. The rack and the face-down pool tiles in
the photo are not labeled. The label boxes come from the 0.08 run, which can only
help that setting. One photo: read it as a direction, not a rate.

| Pipeline | Correct | Wrong | Missed | Extra | Time (this PC, CPU) |
|---|---|---|---|---|---|
| Before: 1920 px, one pass | 65/81 | 6 | 10 | 4 | 1.4 s |
| 3200 px, sliced, tile = 8% of window (kept) | **72/81** | 4 | 5 | 1 | 3.9 s (6 windows) |
| 3200 px, sliced, 10% / 12% / 14% | 72 / 72 / 74 | 6 / 5 / 4 | 3 / 4 / 3 | 1 / 2 / 1 | 8.7 / 9.9 / 12.2 s |

14% was the best here but took 12 s and, on the held-out set below, lost a tile
and added 2 boxes on IMG_4457. 8% is kept.

**Held-out set (1a) unchanged:** `detect` + `classify_v2` still gets 236/237,
before and after (board photos at 3200 px, sliced). Only IMG_4457 was sliced,
and all 28 of its tiles stayed right. The remaining errors on the whole-board
photo are digits on small, far tiles (Orange4→5, Orange13→12, Red13→12) and
Black11 + joker still in one box (read as Red13); other window sizes also swap
a 6 for a 9. Those need training photos of whole boards (TRAINING.md).

```powershell
python tools/evaluate_e2e.py --test <whole-board set> --detector detect/best.pt --classifier classify_v2/best.pt --device cpu
python tools/evaluate_e2e.py ... --no-slice --board-max-side 1920   # the old pipeline
```

## 2. Solver (CP-SAT)

**Method.** Formulation and original implementation: Gal Shoshan (PuLP +
HiGHS), after den Hertog & Hulshof, "Solving Rummikub problems by integer linear
programming", The Computer Journal 49(6), 2006. The project runs the same model
on CP-SAT (`rummikub_greedy.py`). It counts tile types, a (color, value) pair or
the joker. The catalogue holds 185 joker-free sets, and jokers are separate
variables that stand in for a tile inside a chosen set. Runs are capped at 5
tiles (a longer run is always two legal runs) and are joined back together
afterwards. The constraints:

- every board tile stays on the board;
- no tile is used twice;
- every set is a legal RUN or GROUP of 3+ tiles.

The first solve maximizes rack tiles placed, and the points they shed (joker =
30) among equal counts. A second solve keeps that result and maximizes the
number of original sets left untouched, so the result stays readable. A player's
first meld (`first_meld`) is a smaller model: new sets from the rack alone,
worth at least 30 points, with the board left as it is.

A whole call is limited to 5 s, with 0.25 s of that kept back for laying out the
tiles and the final check. If no solution is found in time, or the self-check
fails (`validate_board`, tile-id conservation, the first-meld rule), the solver
returns the input unchanged with `tiles_used_from_rack = 0`.

**Command** (from `project_rummikub_backend/`):

```bash
python benchmark_solver.py
```

Each state is solved 5 times in-process, on a laptop CPU (Intel family 6
model 140, Windows 11, Python 3.12.6, OR-Tools 9.15). The times cover the whole
`solve_rummikub` call, model building included.

| State | Board tiles | Rack tiles | Placed | CP-SAT status | Legal, board kept | Median | Worst |
|---|---|---|---|---|---|---|---|
| 1. Extend and complete | 10 | 6 | 4 | OPTIMAL | yes | 7 ms | 8 ms |
| 2. Full rearrangement | 12 | 4 | 3 | OPTIMAL | yes | 3 ms | 4 ms |
| 3. Crowded late game (seed 3) | 75 | 22 | 22 | OPTIMAL | yes | 63 ms | 64 ms |

1. The best move takes BLACK5 out of a full group of fives to extend the black
   run to 3–8. The joker then stands in for BLUE12 so BLUE13 fits.
2. Three groups (1s, 2s, 3s) have to become three runs to place RED4 and
   BLUE4. YELLOW8 extends a run, and BLACK13 cannot be placed.
3. A seeded random deck: 75 tiles are laid out as a legal board, then 22
   other tiles are the rack. The previous solver, with jokers built into 1,173
   candidate sets, needed about 1.6 s for this state.

A fixed pure-Python loop took 122 ms before and 124 ms after the benchmark, so
this run was not throttled.

**Comparison.** The previous solver, this one, and Gal's original on HiGHS ran
on the same 606 positions: 546 from 8 self-play games (53 of them first melds)
and 60 from shuffled decks. The previous solver has no first-meld rule, so it
skipped those 53. All three placed the same number of tiles on every position
they ran. This solver shed the same points as Gal's original on all 606, and
every board it returned was legal. Median / worst time in ms:

| Positions | Count | Previous solver | This solver | Gal's original (HiGHS) |
|---|---|---|---|---|
| First meld | 53 | - | 0.5 / 10 | 10 / 25 |
| Game, under 40 board tiles | 266 | 9 / 58 | 9 / 49 | 22 / 37 |
| Game, 40+ board tiles | 227 | 26 / 257 | 17 / 85 | 27 / 54 |
| Deck, 54-59 board tiles | 12 | 305 / 607 | 72 / 154 | 35 / 69 |
| Deck, 73-75 board tiles | 12 | 824 / 1134 | 67 / 100 | 37 / 94 |
| Deck, 83-84 board tiles | 12 | 973 / 1489 | 76 / 150 | 26 / 132 |

Gal's original does less per call: it neither keeps original sets nor tracks
tile ids. On the 493 ordinary game positions the previous solver left 5,033 of
5,451 original sets untouched and this one 5,028.

The answers are also checked against an independent exhaustive search
(`tests/test_rummikub_greedy.py`). A normal run takes a sample;
`RUMMIKUB_FULL_TESTS=1` runs all of it (2-3 minutes).

**Live API check** (previous solver). `uvicorn main:app --port 8000`, then a `curl` POST of state 1
to `/solve`: HTTP 200 in 24 ms round trip, `execution_time_ms: 17`, 4 tiles
placed. The board passed `validate_board`, every board tile id was still on
the board, and `original_state` echoed the request. An invalid board returned
HTTP 400 with the failing set named.

## 3. Test suites

| Suite | Command | Result |
|---|---|---|
| Backend | `cd project_rummikub_backend && pytest` | 195 passed |
| Root (synthetic data generator) | `pytest test_rummikub_synth_gen.py` | 2 passed |
| Flutter | `cd Project-Rummikub_frontend && flutter test` | 366 passed |
| Flutter lints | `flutter analyze` | no issues |

The Dart and Python set validators are held to one shared fixture,
`project_rummikub_backend/tests/fixtures/validator_cases.json` (25 set cases, plus
tile counts, points and the first-meld rule).
Both `tests/test_validator.py` and `test/validator_parity_test.dart` read it.
