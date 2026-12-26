# Rummikub Smart Assistant: Flutter app

Photograph the table and your rack, fix what the recognition got wrong, and
get the move that drops the most tiles from your rack. Signed-in players keep
a history of their games, replay solved positions as community challenges,
and climb a leaderboard ranked by the tiles they place in challenges where they
beat the solver.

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
- **Correct tiles**: drag tiles between sets, the rack and the table (on a
  touch screen, after a short press and hold). Dropping a tile on the bare table
  starts a new set, and dropping it on the tile stacks removes it. A tile's
  pencil changes or removes it: it shows on hover, or after a tap on a touch
  screen. Sets can be split, and joined by dragging one onto another by its
  label. Tiles the recognizer was unsure of are
  outlined and can be reviewed one by one; "View photos" shows the photos with
  each tile's box. If Solve is pressed while a set is invalid or a tile appears
  more often than a real Rummikub set allows, the app explains the problem and
  does not solve.
- **Results**: a sidebar at the top left lists the solver's moves (up to
  five, best first) with the tiles each one drops and the sum of their values.
  Above the list is the status of the solve: a green dot and the time it took,
  or a red dot when the search hit its time limit and the result may be
  incomplete. The selected move is shown in full: the tiles placed, a
  step-by-step walkthrough, and before/after boards. On a phone the sidebar is
  a strip pinned above the solution. With no move, the page says to draw a
  tile, or, after a time-out, that the search ran out of time.

## Firestore

| Collection | Content |
|---|---|
| `users` | `display_name`; `tiles_beating_algorithm` (the leaderboard: tiles placed in challenges won against the algorithm), `challenges_beaten`, `challenges_matched`. `total_tiles_dropped` is the old leaderboard, no longer updated. |
| `games_history` | Each solved turn or challenge attempt, with the solution steps. A solve that stopped at its time limit has `timed_out: true` and is shown as "Solved with timeout"; a record without the field was not timed out. |
| `global_arena` | Positions published from solved turns: the community challenges. |
| `arena_attempts` | Challenge attempts; only a win over the algorithm adds to the leaderboard, and only a new best win per challenge. |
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
