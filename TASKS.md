# Tasks

Each student keeps their tasks here as checkboxes. The plan and the gap
analysis behind these lists are in the team's work plan (Student A: vision,
B: backend and deploy, C: Flutter app and Firebase).

## Done before the split: tile editing UI

Auto-sorting, the multi-tile picker, the `+` buttons, tile edit/delete and the
set/rack clear controls are done (`tile_sorting_test.dart`,
`tile_picker_popover_test.dart`, `tile_addition_integration_test.dart`,
`tile_actions_test.dart`, `clear_controls_test.dart`).

Sorting rule, as built: **sets** are sorted after every edit (runs by value,
groups by color; a set with a joker keeps its order). **The rack is not
sorted**: it keeps the order of the rack photo, shelf by shelf
(`Tile.rackRow`), so the screen matches the player's real rack. Tiles added by
hand go at the end.

## Student A: Vision / ML

- [ ] A1. Own test set: 25-30 board + rack photo pairs of our tiles (varied
  light, angles, tables, jokers), labeled, locked as `datasets/own_test/`
  (layout in TRAINING.md §5). Never trained on.
- [x] A2. End-to-end evaluator `tools/evaluate_e2e.py` (+ `test_evaluate_e2e.py`):
  app photo preparation, the backend's crops, the app's thresholds, grouping
  for board photos; weight and threshold sweeps in one run.
- [ ] A3. Measure `detect` / `detect_v2` × `classify` / `classify_v2` on the
  own test set and pick the defaults. (Done on the old held-out photos only,
  EVALUATION.md §1a, cleaned labels: `detect` + `classify_v2` 236/237 tiles,
  10/11 photos exact, no tile missed; measured 2026-11-15, not re-measured
  on 2026-12-08. That set is used up: it cannot rank further changes.)
- [ ] A4. Retrain v3 with real crops of our tiles and real smiley jokers;
  finish the `batch2_review` hand review; tune `DET_CONF` / `MIN_CLS_CONF`
  and the 0.6 review outline (it caught 2 of `classify`'s 4 errors on the
  held-out photos; set it on our own tiles). Rebuild the datasets first
  (A8).
- [ ] A8. Label cleanup.
  - [x] Removed 46 duplicate boxes (same tile labeled 2-4 times, 12 with a
    wrong class) from `your_dataset/train/labels`; each removal is logged in
    `your_dataset/label_fixes.csv`; old labels kept in
    `your_dataset/labels_backup_before_dedup/`.
  - [x] Duplicate-box check (`tools/label_checks.py`, IoU > 0.5): the
    evaluators stop, the dataset builders warn.
  - [ ] Rebuild `datasets/tiles_det`, `tiles_cls`, `tiles_cls_v2`,
    `tiles_det_v2`: they still hold the old duplicates.
  - [ ] Check IMG_4414's Black7 label (the ink looks blue, like the Black7/Blue7
    slip fixed on IMG_4416).
  - [ ] One duplicate box each in `datasets/new_photos/batch2_corrected/train`
    and `corrected_extracted/train` (the builders warn about them).
- [ ] A5. Robustness: other tile sets, dim light, glare, angles; TTA if it helps.
- [ ] A6. Weights backup to a private GCS bucket.
  - [x] `tools/backup_weights.ps1` (snapshot + SHA-256 manifest, restore with
    hash check).
  - [ ] Create the bucket and upload the first snapshot (needs the team's GCP
    project and `gcloud`).
- [ ] A7. Documentation.
  - [x] TRAINING.md without Roboflow, all tools documented; Roboflow-only
    tools and the Workflow JSON deleted.
  - [ ] EVALUATION.md §1 on our own tiles (A1-A3).

## Student B: Backend, solver, deployment

- [x] B1. Ranked moves: `/solve` returns up to 5 `moves`, best first, from the
  move agent in `project_rummikub_backend/agent` (2026-12-07), with a
  `timed_out` flag, and boards that keep the table's sets where they can
  (2026-12-08). The earlier `optimal_state` / `alternatives` fields are gone;
  the app reads `moves` and `timed_out` (see C4).
- [x] B2. Tile-count validation (shared `state_cases` fixture).
- [x] B3. SQLite removed; challenge scoring is a pure function.
- [x] B4. Roboflow paths and `functions/` removed.
- [ ] B5. Cloud Run deploy (DEPLOY.md).
  - [x] `deploy.ps1`, Dockerfile (Python 3.12, CPU torch, pinned to the
    measured versions, weights baked in), `.dockerignore` / `.gcloudignore`,
    `requirements-dev.txt`.
  - [x] Hosting rewrites `/solve` and `/vision/**` to Cloud Run.
  - [x] CORS without credentials, 15 MB body cap, models load at startup,
    recognition off the event loop.
  - [ ] First real deploy: install gcloud, enable billing and the APIs
    (DEPLOY.md), run `.\deploy.ps1 -Hosting`.
  - [ ] Phone build against the Hosting URL, full flow with no laptop.
- [x] B6. Firebase ID-token check on every route but `/health`, and Arena
  scoring on the server (`/arena/submit`, `/solve` with `record: true`,
  client score writes locked in `firestore.rules`) (SCRUM-96).
- [ ] B7. Benchmark `/solve` on Cloud Run. The limit is 3 s, inside the
  agent. On the laptop: `python bench_solve_route.py` (EVALUATION.md §2).

## Student C: Flutter app and Firebase

- [x] C1. Vision goes to the backend's `/vision/workflow` on every platform
  (`lib/config/vision_config.dart`); no Roboflow key or URL left.
- [x] C2. Low-confidence UX: `Tile.confidence` (not serialized), orange
  outline + `?` badge, "Review N uncertain tiles" stepper, "View photos"
  toggle with each tile's box (tap a box to select its tile).
- [x] C3. Tile-count check in `SetValidator.validateTileCounts` (shared
  `state_cases` fixture), shown in the error line; picker quantity capped at 2.
- [x] C4. Ranked moves on the results screen: a sidebar lists the `/solve`
  `moves` (up to 5) with the status of the solve (completed in a time, or
  timed out), and the selected move is shown in full (2026-12-08). A
  timed-out solve is saved to history with `timed_out` and shown as "Solved
  with timeout".
- [x] C5. Correction metrics (time on the correction screen, edits by kind,
  tiles detected / changed) and the detection boxes saved with
  `vision_corrections`; rules: create only, no reads.
- [x] C6. Challenges and leaderboard from Firestore only; challenge attempts
  scored in the app (`lib/logic/challenge_scoring.dart`); leaderboard by
  `users.total_tiles_dropped` with display names; no deletes on read.
- [x] C7. Google sign-in button (firebase_ui_oauth_google).
  - [ ] Enable the Google provider in the Firebase console.
  - [ ] Add the Android debug/release SHA-1 to the Firebase Android app.
- [x] C8. Solution steps saved in `games_history` and shown from History.
- [ ] C9. Cleanup.
  - [x] Delete `lib/example_usage.dart`, drop the `camera` dependency.
  - [x] Rename `lib/models/rummikub_tiles.dart` to `tile_sorting.dart`.
  - [x] Replace the default README.
  - [x] Document the rack-order rule (above).
  - [ ] Real `applicationId` / bundle id: has to be done together with
    registering the new ids in Firebase (`flutterfire configure`), since
    `firebase_options.dart` and Google sign-in are tied to the current ids.
- [ ] Usability test (5+ users, measure correction time) — week 6.
