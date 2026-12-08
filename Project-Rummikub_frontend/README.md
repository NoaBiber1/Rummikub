# Rummikub Smart Assistant: Flutter app

Photograph the table and your rack, fix what the recognition got wrong, and
get the move that drops the most tiles from your rack. Signed-in players keep
a history of their games, replay solved positions as community challenges,
and climb a leaderboard ranked by tiles dropped.

The app talks to the FastAPI backend in `../project_rummikub_backend`
(`/vision/workflow` for tile recognition, `/solve` for the solver) and to
Firebase (Auth, Firestore, Hosting).

## Run

```bash
flutter pub get
flutter run                                   # backend on 127.0.0.1:8000
flutter run --dart-define=SOLVER_HOST=192.168.1.10   # a phone on the same Wi-Fi
flutter run --dart-define=SOLVER_URL=https://host/solve
```

Recognition and solving both need the backend running (see
[DEMO.md](../DEMO.md) or `run_demo.ps1` at the repo root). Without the vision
weights on the backend, recognition fails with a message and manual entry
still works.

| `--dart-define` | Default | Effect |
|---|---|---|
| `SOLVER_URL` | unset | Full `/solve` URL; `/vision/workflow` is taken from the same host. |
| `SOLVER_HOST` | `127.0.0.1` (`10.0.2.2` on the Android emulator) | Backend host on port 8000. |
| `VISION_URL` | next to `/solve` | Override for the recognition endpoint only. |
| `VISION_CONFIDENCE_CUTOFF` | `0.15` | Detections below this are dropped. |
| `VISION_LOW_CONFIDENCE` | `0.6` | Tiles below this are outlined for review on the correction screen. |
| `VISION_DEBUG` | `false` | Shows the recognition summary and a download of the exact JPEGs + JSON. |
| `GOOGLE_CLIENT_ID` | unset | OAuth client id; only desktop builds need it for Google sign-in. |

Hosted web (Firebase Hosting) calls `/solve` and `/vision/workflow` on its own
origin.

## Screens

- **Play**: a tabletop with a photo zone for the table and one for the rack.
  The side drawer holds manual entry, community challenges, history,
  leaderboard and account.
- **Correct tiles**: drag tiles and sets anywhere (or tap one, then a target);
  click between two tiles to split, drag a set's label to unite or move it, and
  drop on the stacks to remove. Tiles the recognizer was unsure of are
  outlined and can be reviewed one by one; "View photos" shows the photos with
  each tile's box. Solve stays disabled while a set is invalid or a tile
  appears more often than a real Rummikub set allows.
- **Result**: the move (or up to three ranked moves), the tiles placed, a
  step-by-step walkthrough, and before/after boards.

## Firestore

| Collection | Content |
|---|---|
| `users` | `display_name`, `total_tiles_dropped` (the leaderboard). |
| `games_history` | Each solved turn or challenge attempt, with the solution steps. |
| `global_arena` | Positions published from solved turns: the community challenges. |
| `arena_attempts` | Challenge attempts; only a new best per challenge adds to the leaderboard. |
| `vision_corrections` | Recognition output, the corrected state, detection boxes and correction time. Write-only for users. |

Rules are in `firestore.rules` (`firebase deploy --only firestore:rules`).

## Test

```bash
flutter analyze
flutter test
flutter test --platform chrome test/vision_image_web_test.dart   # browser-only test
```

`test/validator_parity_test.dart` runs the backend's shared fixture
(`../project_rummikub_backend/tests/fixtures/validator_cases.json`), so the
app and `/solve` accept the same boards.
