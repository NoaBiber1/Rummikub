# Rummikub vision training

The pipeline is a one-class tile detector followed by a 53-class crop
classifier. Both run in the backend
([local_pipeline.py](project_rummikub_backend/local_pipeline.py)) from local
weights:

```
photo -> detector (1024 px, DET_CONF 0.35) -> box + 5% margin per side
      -> crop stretched to 224x224 -> classifier -> class, or "Unknown" below MIN_CLS_CONF
```

On a photo of a whole board the tiles are small. When the median short side
of the first pass's boxes is under 4.5% of the photo's long side
(`SLICE_TRIGGER` in `local_pipeline.py`), the detector runs a second time on
overlapping windows of the photo, sized so that a tile is 8% of a window
(`SLICE_TILE_FRACTION`). The windows' boxes are used; a box of the first
pass is kept only where the windows found nothing. Close-ups and rack photos
keep the single pass.

There are no hosted models. The Roboflow projects were deleted on 2026-11-03,
so the trained weights exist only on disk. Back them up (section 7).

The held-out split is by original photo, so augmented versions of a tile cannot
leak into validation. Every tool shares `tools/tile_crops.py`, so training,
evaluation, auto-labeling and the backend all show the classifier the same
crop (tile box + 5% margin per side, resized to 224x224). The backend loads that
file by path and keeps an inlined copy for the Docker image;
`tests/test_local_pipeline_crops.py` checks the two give identical pixels.

| Weights (git-ignored) | What |
| --- | --- |
| `detect/v1.pt` | detector v1 (`train_models.py`) |
| `runs/detect_v2/best.pt` | detector v2, fine-tuned with the corrected hard photos (`train_detector_v2.py`) |
| `runs/synthetic_v3/detector_v3.pt` | detector v3, fine-tuned on Kaggle with synthetic photos of our own tiles (branch `synthetic-own-tiles`) |
| `detect/best.pt` | the detector the app ships, tracked in git: a copy of detector v3 since 2026-12-14 (v2 from 2026-12-08) |
| `classify/best.pt` | classifier v1 (`train_models.py`) |
| `classify_v2/best.pt` | classifier v2, fine-tuned with restyled crops of a second tile set (`train_classifier_v2.py`); tracked in git for rollback |
| `classify_v3/best.pt` | classifier v3, the classifier the app ships since 2026-12-14, tracked in git: fine-tuned together with detector v3 (`runs/synthetic_v3/classifier_v3.pt`) |

## 1. Prepare data locally

```powershell
python tools/make_detector_dataset.py
python tools/make_classifier_dataset.py
```

Results (all git-ignored, under `datasets/`):

| File | What it is |
| --- | --- |
| `tiles_det/` | one-class detector dataset, image-level train/val split (`split.txt`) |
| `tiles_cls/train` | real crops (`real_*`) + augmented/recolored crops (`aug_*`), ~180 per class |
| `tiles_cls/val` | only untouched real crops from the held-out photos |
| `tiles_cls/report.txt` | per-class counts and warnings |
| `tiles_cls/review/*.jpg` | contact sheets, one row per class: **look at them** |
| `tiles_cls/suspect_labels.csv` | source tiles whose analysed ink color disagrees with the label |

Recoloring and the label check use `tools/tile_ink.py`, which finds the printed
digit's ink and its color (HSV thresholds calibrated on the real photos). It is
a library for the dataset scripts, not a command.

### Review the generated data (5 minutes, worth it)

1. Open `datasets/tiles_cls/review/Black.jpg`, `Blue.jpg`, `Orange.jpg`,
   `Red.jpg`. Every cell in a sheet must show that sheet's ink color. The first
   four columns are real tiles; the rest are augmentations.
2. Open `suspect_labels.csv`. These are tiles where your *tag* (not the model)
   looks wrong, e.g. a red tile tagged Blue5. Fix the class id in
   `your_dataset/train/labels/<photo>.txt` (or ignore them: they are already
   excluded from training and validation).
3. Digit mistakes (a tile showing 8 tagged as 5) cannot be detected by color
   analysis. They show up in the sheets as a cell whose digit differs from the
   row label. After the first training run, tiles that the classifier confidently
   disagrees with are the next candidates to fix.

## 2. Train on Colab

Zip this repository (or only `datasets`, `tools`, `your_dataset`) and put it in
Google Drive. In Colab choose **Runtime > Change runtime type > T4 GPU**:

```python
from google.colab import drive
drive.mount("/content/drive")
```

```bash
%cd /content/drive/MyDrive/rummikub
!pip install -q "ultralytics>=8.3,<=8.3.40" pyyaml pillow opencv-python-headless
!python tools/train_models.py --device 0
```

The `ultralytics<=8.3.40` pin dates from Roboflow, which only accepted weights
from that range. It is kept so new weights are trained the same way as the
current ones. Inference does not need it: the backend loads these weights with
ultralytics 8.4.

Expected weights:

- `runs/rummikub/detect/weights/best.pt`
- `runs/rummikub/classify/weights/best.pt`

## 3. Fine-tune (v2, v3)

A fine-tune starts from the current weights and writes only under its
`--output`, so the weights in use are never touched. Each step builds a *copy*
of the dataset with the new data added.

**Detector**, with box-corrected hard photos (section 8):

```powershell
python tools/make_detector_v2_dataset.py --corrected datasets/new_photos/corrected_extracted --repeat 4
python tools/train_detector_v2.py --weights detect/v1.pt --device 0 --epochs 40
```

`make_detector_v2_dataset.py` copies `datasets/tiles_det` to
`datasets/tiles_det_v2` and adds every corrected photo `--repeat` times under
different names, because they are few next to the original 44. Validation stays
the old 11 photos. `train_detector_v2.py` turns early stopping off; use
`last.pt`, because `best.pt` is picked on the old photos only.

**Classifier**, with a second tile set's look and with reviewed real crops:

```powershell
python tools/make_restyled_dataset.py --preview          # contact sheet only, check it first
python tools/make_restyled_dataset.py --per-class 120
python tools/train_classifier_v2.py --weights classify/best.pt --data datasets/tiles_cls_v2 --device 0
```

`make_restyled_dataset.py` copies `datasets/tiles_cls` to
`datasets/tiles_cls_v2` and adds `syn_*` crops: real tiles redrawn in the look
of a second set (vivid ink, a colored heart in a round dimple, a whiter face),
also seen from oblique angles. Digit shapes stay real. Its `--source` also
accepts the `train/` folder written by `review_crops.py collect` (section 8),
which is how real crops of our own tiles get in. `val` stays the old real crops, so it only shows
whether the old set got worse. Judge the new weights on our own test set
(section 5).

## 4. Evaluate

Three tools, from the narrowest to the one that matters:

| Tool | Measures | On |
| --- | --- | --- |
| `evaluate_detector.py` | detector recall and precision, optional test-time augmentation (`--augment`) | any `images/` + `labels/` folders (`--set`, repeatable) |
| `evaluate_pipeline.py` | detector recall, classifier top-1, exact photos | the held-out photos of `your_dataset` (`split.txt`) |
| `evaluate_e2e.py` | what the app gets: tile accuracy, exact and ready-to-solve photos, fixes per photo, review outline hit rate | our own test set (section 5) |

```powershell
python tools/evaluate_detector.py --weights runs/detect_v2/best.pt --set datasets/tiles_det/val --conf 0.25 0.35
python tools/evaluate_pipeline.py --detector detect/best.pt --classifier classify/best.pt --device cpu
```

`evaluate_e2e.py` runs each photo the way the app does. The photo is prepared
like the Flutter app prepares it. Then it goes through the backend's own crop
code, with the app's rules: below `MIN_CLS_CONF` a tile is "Unknown" and the
app drops it, and below `VISION_LOW_CONFIDENCE` (0.6) the app outlines it for
review. Board photos are then grouped with `vision_grouping.py`. A board photo
is *ready* when every tile is right and every set it groups is valid, so it
could be solved with no correction.

Several detectors, classifiers and thresholds can be compared in one run. Each
model runs once; the thresholds are applied afterwards, so a sweep is cheap:

```powershell
python tools/evaluate_e2e.py --test datasets/own_test `
  --detector detect/v1.pt runs/detect_v2/best.pt `
  --classifier classify/best.pt classify_v2/best.pt `
  --det-conf 0.25 0.35 0.45 --min-cls-conf 0.2 0.35 0.5 --device cpu `
  --json runs/e2e.json
```

It prints one report per combination and a ranking at the end. `--per-photo`
lists every photo. Pick the defaults by these numbers, then set them in the
backend: `DET_CONF` in `local_pipeline.py`, and the `MIN_CLS_CONF` environment
variable.

## 5. Our own test set

The graders photograph our tiles, so the models are judged on our tiles too:
25-30 board photos and the matching rack photos. Vary the light, the angle and
the table, and include jokers. These photos are **never** trained on: keep them
out of every `--source` and `--corrected` folder.

```
datasets/own_test/
  data.yaml              # copy of your_dataset/data.yaml (the 53 class names)
  board/images/*.jpg     board/labels/*.txt
  rack/images/*.jpg      rack/labels/*.txt
```

Labels are 53-class YOLO txt in the order of `data.yaml`, drawn on the
**upright** photo (EXIF rotation applied). A board photo must show a legal board
(every set valid), as in a real game. Otherwise "ready" cannot be measured.

The quickest way to label is to correct the model's guesses:

1. `python tools/autolabel.py --input <photos> --detector detect/best.pt --classifier classify_v3/best.pt --out autolabeled/own_test`
   writes upright copies (`images/`), 53-class guesses (`labels/`) and
   `predictions.json` with the uncertain tiles marked.
2. Fix every box and class in a local labeling tool that reads and writes YOLO
   txt with the class order of `data.yaml`, such as Label Studio or labelImg.
   Nothing has to leave the PC.
3. Copy `images/` and the fixed `labels/` into `board/` or `rack/`.

## 6. Use new weights in the backend

```powershell
cd project_rummikub_backend
$env:DETECTOR_WEIGHTS = "$PWD\..\detect\best.pt"
$env:CLS_WEIGHTS = "$PWD\..\classify_v3\best.pt"
$env:MIN_CLS_CONF = "0.35"        # optional, this is the default
uvicorn main:app --port 8000
```

Both paths are required: `/vision/workflow` answers 503 without them.
`run_demo.ps1 -Detector <path> -Classifier <path>` does the same for the local
demo (see DEMO.md).

## 7. Back up the weights

Roboflow is gone, so a lost disk would mean retraining. Every weight set worth
keeping goes to a private Google Cloud Storage bucket. (The Cloud Run deploy
does not read the bucket: `deploy.ps1` takes the weights from local files.)

```powershell
.\tools\backup_weights.ps1 -Bucket <bucket> -DryRun     # prints the gcloud commands
.\tools\backup_weights.ps1 -Bucket <bucket>             # uploads today's snapshot
.\tools\backup_weights.ps1 -Bucket <bucket> -Restore -Snapshot 2026-11-15
```

A snapshot is `gs://<bucket>/weights/<date>/<path>` plus a `manifest.json` with
the size and SHA-256 of each file. Uploads never overwrite an object. Restore
downloads to `weights_restore/<date>/` and checks every hash. `-Files` picks
other weights than the four in the table above. The one-time bucket setup is in
the script's header. The bucket must stay private, and keys are never written
to the repo.

## 8. Active-learning loop

After training, pre-label new photos:

```powershell
python tools/autolabel.py --input new_photos `
  --detector runs/rummikub/detect/weights/best.pt `
  --classifier runs/rummikub/classify/weights/best.pt `
  --out autolabeled
```

It writes upright copies of the photos (`images/`), 53-class guesses
(`labels/`), one-class boxes (`detector_labels/`), every crop (`crops/`) and
`predictions.json`, where crops below `--review-conf` are marked
`needs_review`. Do not evaluate on images that have entered training.

Correct the **boxes** of `images/` + `detector_labels/` in a local labeling tool
(section 5). Put the training photos with their corrected boxes in
`<folder>/train/images` + `<folder>/train/labels`; that folder is the
`--corrected` input of `make_detector_v2_dataset.py`. Keep the photos meant for
testing out of it. Then sort the tiles into class folders, fix the folders by
hand, and write the reviewed classes back as 53-class labels:

```powershell
python tools/review_crops.py sort --export datasets/new_photos/batch2_corrected `
  --out autolabeled/batch2_review --classifier classify_v2/best.pt
python tools/review_crops.py collect --review autolabeled/batch2_review --out datasets/new_photos/batch2_labeled
```

In the review folders, move a crop into its right class folder, or into
`_reject` when it is not a readable face-up tile. A crop's name starts with the
classifier's confidence, so sorting by name lists the doubtful ones first.
`sort` never writes into an existing folder. Photos from a `test` split, or
named by `--holdout`, end up in `holdout/`, apart from `train/`. `train/` is a
`--source` for `make_classifier_dataset.py` and `make_restyled_dataset.py`.
