# Evaluation

Section 1 (vision) gives the date of each of its measurements, 2026-11-15
and 2026-11-26. Its numbers **were not measured again on 2026-12-08**: the
weights and the photo sets are not in the working copy that was used that
day. Section 2 (the solver) and the backend and agent rows of section 3 were
measured on 2026-12-08 with the code in this repository. The commands are
given so every number can be reproduced.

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
  `detect_v2`. Since 2026-12-14 the app ships detector v3 and classifier v3
  instead (section 1d).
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

### 1d. Our own tile set, v2 / v3 / v4 weights (2026-12-14)

**Why.** The graders photograph our tile set (cream tiles, a round "RUMMIKUB
INTERNATIONAL" seal under the number), so the weights are chosen on photos of
that set, not on general photos.

**Data.** 16 photos of our set on two tables (`datasets/own_set`, not in git):
11 close-ups of 7-28 tiles (IMG_4783-4793) and 5 photos of the whole set spread
out, about 106 tiles each (IMG_4796-4801, `datasets/own_set_clean`). The
close-ups are the photos the synthetic data of v3 and v4 was cut from, so only
the 5 whole-set photos are clean for every model. Labels: boxes from detector v4
(13 boxes on objects off the table removed), classes from classifier v3, every
crop checked by eye (no class changed; 6 and 9 read from the seal). In each
whole-set photo every tile appears exactly twice (one Red4 is out of frame in
IMG_4799), a check that does not depend on any model. The tiles lie loose, not in
sets, so "ready" is not measured.

| Detector + classifier | Correct (5 whole-set photos, 529 tiles) | Wrong | Missed | Extra | All 16 photos (663 tiles) |
|---|---|---|---|---|---|
| **v3 + v3 (shipped since 2026-12-14)** | **529** | 0 | 0 | 2 | **663** |
| v4 + v3 | 529 | 0 | 0 | 5 | 663 |
| v4 + v2 | 527 | 2 | 0 | 3 | 660 |
| v3 + v2 | 526 | 3 | 0 | 2 | 658 |
| v4 + v4 | 519 | 10 | 0 | 2 | 652 |
| v2 + v3 | 518 | 0 | 11 | 7 | 652 |
| v2 + v2 (shipped until 2026-12-14) | 515 | 3 | 11 | 5 | 648 |

- **Detector v2 misses 11 tiles** on the whole-set photos with any classifier;
  v3 and v4 miss none.
- **Classifier v2 reads black as blue** (Black8→Blue8, Black5→Blue5).
  **Classifier v4 is worse than v3** (Black9→Black6 4×, Blue2→Black2 3×).
- **Every extra box is on an object off the table** (laptop keyboard, the rack
  box, a plastic bag), none among the tiles. One is read Black8 at 0.99, so no
  threshold removes it: keep other objects out of the photo.
- On 15 web and stock photos of other tile sets (box labels only) detector v4
  misses fewer tiles than v3 (13 vs 19); we ship v3 because only our set counts.
- Rack photos of our set are not tested yet.

`detect/best.pt` is now detector v3 (`runs/synthetic_v3/detector_v3.pt`) and the
default classifier is `classify_v3/best.pt`; v2 stays in `runs/detect_v2/best.pt`
and `classify_v2/best.pt`.

```powershell
python tools/evaluate_e2e.py --test datasets/own_set_clean --detector runs/detect_v2/best.pt detect/best.pt runs/synthetic_v4/detector_v4.pt --classifier classify_v2/best.pt classify_v3/best.pt runs/synthetic_v4/classifier_v4.pt --per-photo
```

### 1e. Recognition correction (2026-12-20)

**What.** The spec's metric "recognition correction ability": how close the
recognition is before the user corrects it, how long the correction takes, and
whether the state after correction is a legal game state. On every Solve after
a photo the app stores one record in the Firestore collection
`vision_corrections` (recognized state, corrected state, `duration_ms` from
recognition to Solve, edits by kind, `tiles_detected`, `tiles_changed`).
`tools/correction_stats.py` reads them; it never writes.

**Data.** All 13 records in the collection on 2026-12-20, in three groups:

- **Team rounds (5)**, 2026-12-04 to 2026-12-09: our own testing of the app,
  corrected by team members (not a planned measurement; four of them are
  photos with 31 detected tiles). They are from before 2026-12-14, when
  detector v3 and classifier v3 replaced v2 (section 1d), so they most likely
  show the old weights.
- **Claude rounds (8)**, 2026-12-20, current weights, live app: the
  corrections were made by an AI assistant (Claude) driving the app in a
  browser, **so their times are not human correction times**.
  - **A. Internet table + our rack (5).** Every one uses the same table photo
    from the internet (Wikimedia Commons `Rummikub_-_2.JPG`, 44 tiles, not our
    tile set) with a different rack photo of our own set (the same 20 tiles:
    on the rack three times, loose on a table, in the box). Because an
    internet table plus our rack hold more than one tile set, each round had
    to delete 3 rack tiles (blue 7, black 10, yellow 12) to pass the
    tile-count check; these deletions count in `tiles_changed` but are not
    recognition errors.
  - **B. Internet photos only (3).** Table and rack both from Wikimedia
    Commons, none of them our tile set: `Rummikub.jpeg` (three 12s) as the
    table with the racks `Rummikub_(3604168882).jpg` (22 tiles) and
    `Rummikub_-_3.JPG` (21 tiles, far end blurry); then
    `Rummikub_-_Flickr_-_brewbooks.jpg` (a whole tile set laid out as 8 runs
    of 1-13 plus 2 jokers, 106 tiles) as the table with `Rummikub.jpeg` as the
    rack. In that last round the table already holds every tile, so the 3 rack
    12s had to be deleted and the 2 jokers moved to the rack (forced, not
    recognition errors).

| Metric | Team (5) | Claude A: internet table + our rack (5) | Claude B: internet only (3) | All (13) |
|---|---|---|---|---|
| Correction time, mean / median | 91.5 s / 87.8 s | 269.5 s / 213.3 s (not human) | 163.3 s / 163.5 s (not human) | 176.5 s / 170.9 s |
| Edits per photo pair (mean) | 12.8 | 15.2 | 9.0 | 12.8 |
| Recognition accuracy before correction (1 − tiles changed ÷ tiles detected) | 79.5% (31 of 151) | 90.6% (30 of 320); 95.3% (15 of 320) without the forced deletions | 87.5% (20 of 160); 88.8% (18 of 160) without the forced deletions | 87.2% (81 of 631) |
| Rounds with no correction needed | 0 of 5 | 0 of 5 | 0 of 3 | 0 of 13 |
| Accuracy after correction (corrected states that pass `validate_board` + `validate_tile_counts`) | 100% (5 of 5) | 100% (5 of 5) | 100% (3 of 3) | 100% (13 of 13) |

Edits by kind, all 13 rounds: move 63, edit 47, delete 34, confirm 13,
split 5, move set 4, add 1.

- **Our own tiles: 100 of 100 rack tiles recognized correctly** in the Claude
  A rounds (5 rack photos x 20 tiles, including loose tiles and tiles lying in
  the box). All the recognition errors in group A were on the internet table
  photo: blue 5 read as yellow 3, blue 10 read as blue 6, red 10 read as
  red 6, the same in every round. The grouping also split or merged 3 sets,
  which the player fixes with moves and Split (they do not count in
  `tiles_changed`).
- **Group B shows where recognition is weaker: other tile sets photographed
  at an angle.** The whole laid-out set (106 tiles, flat, from above) was
  recognized 106 of 106 correct. The two angled rack photos had 7 of 22 and 6
  of 21 tiles wrong (mostly the value: 5 read as 1 or 3, 3 and 4 read as 1, a
  joker read as red 3; tiles at the blurry far end) plus 2 boxes on non-tiles. The
  three 12s were read with blue 12 as blue 11 every time.
- **Accuracy after correction is 100%**, as expected: the app blocks Solve on
  an invalid state, and the script checks every stored state again with the
  backend's validator.
- `tiles_changed` counts tiles whose color or value the user changed, tiles
  deleted, and tiles added by hand, so a missed tile and a box on a non-tile
  both count as errors. A tile that is first edited and then deleted counts
  once.
- `confirm` (marking a tile as checked) is counted in `edit_count`, although
  it changes nothing.
- Still open: human correction times on the current weights. TODO: at least
  10 rounds by team members on our own tile set (board and rack), then
  `--since` the day of the first round.

```powershell
pip install google-cloud-firestore pydantic   # once
$env:GOOGLE_APPLICATION_CREDENTIALS = "$HOME\Downloads\<service-account key>.json"   # never in the repository
python tools/correction_stats.py --per-record                       # every record
python tools/correction_stats.py --since YYYY-MM-DD --per-record    # one group only
```

## 2. Solver (the move agent)

**Method.** `/solve` finds its moves with the greedy move agent in
`project_rummikub_backend/agent` (one function, `get_move`; the interface is
in `agent/greedy_advisor.md`, the method in `agent/greedy/HOW_IT_WORKS.md`).
The agent writes the position as an integer program over tile types, a
(color, value) pair or the joker, and solves it with the HiGHS solver
(`highspy` 1.15.1). Runs are capped at 5 tiles in the model (a longer run is
always two legal runs) and are joined back together afterwards. The
constraints:

- every board tile stays on the board;
- no tile is used twice;
- every set is a legal RUN or GROUP of 3+ tiles;
- on a first meld, only new sets from the rack, worth at least 30 points.

The agent returns up to 5 moves, best first: more rack tiles played first,
then the higher sum of their values (a joker counts 30). After each move it
rules out exactly that move and solves again.

The search works on the board as loose tiles. `solver.py` also gives the
agent the sets on the table, and each move's board is then rearranged, by
plain Python with no extra solve, to keep those sets where it can. It keeps
many sets, not always the largest possible number (section 2c).

A whole call never runs longer than 3 s; the limit is inside the agent. When
it is reached, the agent returns what it has found and says so, and the
`/solve` answer has `"timed_out": true`. `solver.py` converts every move to
the app's tiles and checks it (`validate_board`, tile-id conservation, the
first-meld rule); a move that fails is logged and not returned.

Everything below was measured on 2026-12-08, unless a line says otherwise, on
one laptop (Windows 11, 12th Gen Intel Core i7-1255U, Python 3.14.2, highspy
1.15.1). This laptop's speed drifts by more than 10% from run to run, so
numbers from different runs are not compared with each other.

### 2a. The agent on its 2,716 test positions

```bash
cd project_rummikub_backend/agent/greedy
python bench_rummikub_greedy.py               # about 2 minutes
python bench_rummikub_greedy.py --with-sets   # the sets on the table are given as well
```

Every position is solved once, as a first call, in random order. The
positions come from games of 2 to 4 players at four stages of play, random
positions, a stress set and small rule cases. Every answer is checked: move
1 has the tiles and the value sum recorded for the position, every move is
legal, the list is ordered and holds no move twice. Milliseconds per call:

| | positions | mean | median | 95% | 99% | max | time-outs |
|---|---|---|---|---|---|---|---|
| All positions | 2,716 | 43.1 | 16.7 | 157.8 | 321.5 | 690.2 | 0 |
| No joker in play | 885 | 11.6 | 4.1 | 47.3 | 111.7 | 204.2 | 0 |
| One joker in play | 954 | 34.2 | 14.9 | 126.0 | 205.7 | 445.9 | 0 |
| Both jokers in play | 877 | 84.7 | 63.8 | 258.1 | 404.0 | 690.2 | 0 |
| First melds | 595 | 20.4 | 5.2 | 98.5 | 162.5 | 351.1 | 0 |
| Ordinary turns | 2,121 | 49.5 | 23.5 | 175.0 | 324.4 | 690.2 | 0 |
| All positions, `--with-sets` | 2,716 | 40.7 | 14.6 | 154.0 | 290.0 | 613.2 | 0 |

The two runs were made one after the other, not paired; the paired comparison
is in 2b.

**In a `python:3.12-slim` container** (Python 3.12.16 and the pinned
requirements, as in the server image; Docker on the same laptop) the same two
commands gave mean 26.2 ms, median 10.1, 95% 100.6, max 475.7 without the
sets, and mean 28.5 ms, median 10.2, 95% 111.9, max 367.7 with them. No call
ran out of time and every answer was correct. Called from 8 threads at once,
the agent gave the same answers as one call at a time on 240 positions.

### 2b. What the time-out flag and the sets cost

Three versions of the agent were compared in one process: before both
changes, with the time-out flag (a solver is created for every call), and
the current agent (the flag, and the sets on the table). Every test position
was solved by all three back to back, the order rotating, and the run was
repeated three times. Mean milliseconds per `get_move` call over all 2,716
positions:

| Repeat | Before | With the flag | With the flag and the sets |
|---|---|---|---|
| 1 | 44.28 | 44.19 (−0.2%) | 44.34 (+0.3% on the flag version) |
| 2 | 45.06 | 44.95 (−0.3%) | 44.88 (−0.1%) |
| 3 | 39.30 | 39.36 (+0.1%) | 39.50 (+0.3%) |

- The flag costs nothing that can be measured: creating a solver takes about
  0.2 microseconds.
- The sets cost about 3% on ordinary turns (+3.1%, +3.0%, +3.5%) and save
  about 27% on first melds (−24.5%, −27.5%, −28.0%), where the table's sets
  are returned as given and the board needs no solve of its own.
- In all three repeats every answer of the two newer versions was identical
  to the old one in the tiles played, the counts, the value sums and the
  order of the moves. No call ran out of time; the slowest of all the calls
  took 847.5 ms.

The medians, the 95th percentiles, the maxima and the rejected variants (an
exact method costs 19% to 92%) are in `agent/greedy/HOW_IT_WORKS.md`,
section 8.

### 2c. How many of the table's sets a move leaves unchanged

Counted for move 1, on ordinary turns that have a move:

| Boards | Sets | Before | Now |
|---|---|---|---|
| The 2,716 test positions (stored as loose tiles; each board was given the sets the agent's model lays out for it) | 17,493 | 7,064 (40.4%) | 8,995 (51.4%) |
| 1,500 random boards with a real set structure (1,394 have a move) | 12,249 | 3,372 (27.5%) | 4,967 (40.6%) |

Over all the moves of an answer the shares are 34.7% → 47.3% on the test
positions and 27.0% → 40.0% on the random boards. On 500 of the test
positions an exact method reached 73% where the method in use reaches about
50%; it was not adopted because it made a call 19% to 92% slower
(measured 2026-12-07 on trial code).

The first row is printed by `python bench_rummikub_greedy.py --with-sets`.
The random boards are those of the generator in
`project_rummikub_backend/tests/test_solve_moves.py`.

### 2d. `/solve` end to end

```bash
cd project_rummikub_backend
python bench_solve_route.py
```

400 seeded states with a real set structure go through the route, one request
each: 200 ordinary, 100 crowded boards, 40 stress states (boards up to 95
tiles, racks up to 33) and 60 first melds. Every answer is then checked
completely (legal boards, rank order, ids from 1, counts, value sums, every
tile id conserved, steps that lead to the board). Milliseconds:

| | states | mean | median | 95% | 99% | max |
|---|---|---|---|---|---|---|
| Whole request, all states | 400 | 73.4 | 50.0 | 253.8 | 339.5 | 570.9 |
| Ordinary | 200 | 37.4 | 25.3 | 96.2 | 134.6 | 215.4 |
| Crowded | 100 | 123.1 | 105.7 | 290.6 | 333.0 | 339.5 |
| Stress | 40 | 222.7 | 202.3 | 453.4 | 570.9 | 570.9 |
| First meld | 60 | 11.1 | 8.6 | 25.0 | 31.6 | 31.9 |
| `execution_time_ms` | 400 | 64.4 | 40.5 | 240.0 | 327.0 | 559.0 |
| The agent alone | 400 | 60.9 | 37.8 | 232.8 | 317.5 | 543.9 |
| Conversion and steps | 400 | 3.6 | 1.2 | 13.6 | 20.5 | 36.9 |

No request came near the 3-second limit and no answer was flagged
`timed_out`. 239 answers had 5 moves, 91 had none. The first request of a
process took 516 ms (start-up of the route and of HiGHS); it is not in the
table. Move 1 left 1,232 of 3,027 table sets unchanged (41%).

In the `python:3.12-slim` container, with Docker's CPU limit
(`docker run --cpus`) and `python bench_solve_route.py --states 200`:

| CPUs | mean | median | 95% | max | time-outs |
|---|---|---|---|---|---|
| 4 | 63.6 ms | 37.5 | 220.7 | 485.4 | 0 |
| 2 | 68.4 ms | 43.5 | 223.6 | 428.1 | 0 |

**Live API check.** `uvicorn main:app` on the laptop, requests over HTTP:

- `GET /health` answered `{"status": "ok"}`.
- Board red 7-8-9, rack red 10, red 11, blue 2: HTTP 200, two moves (2 tiles
  worth 21, then 1 tile worth 10), `moves_count` 2, `timed_out` false,
  `execution_time_ms` 3 (the first request of the process: 39). In move 1 the
  run keeps its id and the step reads "Place Red 10, Red 11 from your rack
  onto the run [Red 7, Red 8, Red 9]".
- The same board with only blue 2 in the rack: `moves` empty, `moves_count`
  0, `timed_out` false, `execution_time_ms` 1.
- A group with two red 5s: HTTP 400, "Set 1 (id=bad) is not a valid GROUP:
  colors must be strictly unique (duplicate RED)."
- 120 varied states, sent one at a time and then from 8 clients at once: all
  120 answers identical, all passed the full check, none flagged
  `timed_out`. The slowest request took 779 ms one at a time and 1,577 ms
  with 8 clients at once: requests that run together share the CPUs.

## 3. Test suites

| Suite | Command | Result |
|---|---|---|
| Backend | `cd project_rummikub_backend && pytest` | 176 passed (2026-12-08: laptop, Python 3.14.2; `python:3.12-slim` container, Python 3.12.16) |
| Move agent | `cd project_rummikub_backend/agent/greedy && python -m unittest test_rummikub_greedy` | 71 tests OK (2026-12-08: laptop, 523 s; `python:3.12-slim` container, 482 s) |
| Move agent, timing test | `python bench_rummikub_greedy.py` (same folder) | passed: every answer correct, no call over 3 s (section 2a) |
| `/solve` timing and full check | `cd project_rummikub_backend && python bench_solve_route.py` | passed (section 2d) |
| Recognition-correction stats | `pytest test_correction_stats.py` | 6 passed (2026-12-20) |
| Root (synthetic data generator) | `pytest test_rummikub_synth_gen.py` | 2 passed (2026-10-29; not run again on 2026-12-08) |
| Flutter | `cd Project-Rummikub_frontend && flutter test` | 540 passed (2026-12-20, Flutter 3.50.3) |
| Flutter lints | `flutter analyze` | no errors or warnings; 46 notes, all the same deprecation notice of Flutter 3.50.2 on `package:flutter/material.dart` imports (2026-12-08) |

The Dart and Python set validators are held to one shared fixture,
`project_rummikub_backend/tests/fixtures/validator_cases.json` (25 set cases,
9 whole-state cases, 9 points cases and 7 first-meld cases).
Both `tests/test_validator.py` and `test/validator_parity_test.dart` read it.
