# Running the demo locally

## One command

From the repo root, in PowerShell:

```powershell
.\run_demo.ps1
```

The script:

1. starts the backend (`uvicorn main:app --port 8000`) in a second window;
2. waits until `/health` answers;
3. runs the Flutter app in Chrome against it.

Sign-in and scores (SCRUM-96): every backend route except `/health` needs
the app's Firebase ID token, which the app sends by itself once you are signed
in. Solving from the app also saves the game and the leaderboard points to
Firestore from the backend. Solving works without Google credentials: the
move is shown and the result screen says the game was not saved. To save
scores from a local backend, sign in once (needs the Google Cloud CLI and a
Google account with access to the Firebase project):

```powershell
gcloud auth application-default login
```

Community challenges (`/arena/submit`) do need the credentials: without them
they answer 503 ("Score storage is unavailable, try again.").

Vision setup:

- The backend runs the local detector and classifier, so recognition needs
  both weight files on this PC. `run_demo.ps1` and
  `run_dev.ps1` use the pair the cloud runs by default (`-Classifier
  classify_v3\best.pt`, `-Detector detect\best.pt`, both v3); pass
  `-Classifier classify_v2\best.pt` or `-Detector runs\detect_v2\best.pt`
  for the previous v2 pair.
- Without them, `/vision/workflow` answers 503; manual entry and solving still
  work.

To run on another target, pass a `flutter devices` id, for example
`.\run_demo.ps1 -Device windows`. On a phone, the backend address has to be
reachable from the phone (see `SOLVER_HOST` below).

**On a phone**, connect it by USB (developer mode + USB debugging), confirm it
shows in `flutter devices`, then run:

```powershell
.\run_demo.ps1 -Lan -Device <your-phone-id>
```

`-Lan` finds this PC's Wi-Fi address, starts the backend on `0.0.0.0` so the
phone can reach it, and points the app at it, for both solving and
recognition. Pass `-HostAddress 192.168.1.x` to choose the
address yourself, and `-DryRun` to print the commands without starting them.

Before the first run, load `http://<pc-ip>:8000/health` in the phone's browser.
If it does not open, allow the port once in an admin PowerShell:

```powershell
New-NetFirewallRule -DisplayName 'Rummikub backend 8000' -Direction Inbound -LocalPort 8000 -Protocol TCP -Action Allow
```

Prerequisites, once:

```powershell
cd project_rummikub_backend; pip install -r requirements.txt; cd ..
cd Project-Rummikub_frontend; flutter pub get; cd ..
```

Signing in uses the project's Firebase Auth. Email/password sign-up works from
the sign-in screen.

## Demo script (about 3 minutes)

1. **Play** tab → **Step 1, Table photo** → Camera or Gallery. The step card
   shows the preview, file name and size, and turns **Done**.
2. **Step 2, Rack photo** unlocks → take the rack photo.
3. **Recognize tiles** → the correction screen opens with the recognized sets.
   Tap a tile, then tap a **+** to move it. Tap it again to change its color
   or value. Invalid sets get a red border, and **Solve** stays disabled until
   every set is legal.
4. **Solve** → the results screen shows:
   - a sidebar at the top left with the solver's moves (up to 5, best first):
     rank, and which rack tiles each plays;
   - above the list, a warning when the search timed out and the result may
     be incomplete;
   - for the selected move: the tiles placed from the rack, highlighted, the
     step-by-step walkthrough, and the board after and before the move.

   Click another entry in the sidebar to see that move. The best move is
   saved to **History**.
5. Back twice → both photos are still on the capture screen. Retake just one
   of them, or tap **Start over**.

**Enter tiles manually** skips the camera. **Community challenge** replays
solver puzzles from other players (from Firestore; the app scores the attempt).
**Leaderboard** ranks players by tiles dropped.

On the correction screen, tiles the recognizer was unsure of (below
`VISION_LOW_CONFIDENCE`) are outlined with a `?`: tap one and answer
**Yes**, or **No** to pick the right tile (Solve does not wait for it). A tile
with a `!` is one there are too many of. The photo button in the app bar shows
the photos, each tile marked with what it was read as. The backend returns up to 5 ranked `moves` and a `timed_out`
flag (see the quick check below), and the results screen lists them in its
sidebar. The app and the backend must be on the same response: the app cannot
read the earlier one (`optimal_state` plus `alternatives`).

## Running the parts by hand

Backend (from `project_rummikub_backend/`):

```powershell
$env:CLS_WEIGHTS = "$PWD\..\classify\best.pt"      # tile recognition needs both weight files;
$env:DETECTOR_WEIGHTS = "$PWD\..\detect\best.pt"   # without them /vision/workflow answers 503 and /solve still works
uvicorn main:app --port 8000
```

Quick check (any route but `/health` needs a Firebase ID token; copy one from
a signed-in app, e.g. `await FirebaseAuth.instance.currentUser!.getIdToken()`):

```bash
curl http://127.0.0.1:8000/health
curl -X POST http://127.0.0.1:8000/solve -H "Content-Type: application/json" \
  -H "Authorization: Bearer $ID_TOKEN" \
  -d '{"board":[{"id":"reds","type":"RUN","tiles":[{"id":"r7","color":"RED","value":7},{"id":"r8","color":"RED","value":8},{"id":"r9","color":"RED","value":9}]}],"rack":[{"id":"r10","color":"RED","value":10}]}'
```

The answer has `"moves"` with one move (`"id": 1`, `"tiles_used_from_rack": 1`,
`"value_sum": 10`, the run red 7-10 under its old id `reds`),
`"moves_count": 1` and `"timed_out": false`. The full format is in
`project_rummikub_backend/architecture.md`, section 4B.

App (from `Project-Rummikub_frontend/`):

```powershell
flutter run -d chrome                                    # backend on 127.0.0.1:8000
flutter run --dart-define=SOLVER_HOST=<pc-ip>            # a phone on the same Wi-Fi
```

Tests:

```powershell
cd project_rummikub_backend; pytest; cd ..
pytest test_rummikub_synth_gen.py
cd Project-Rummikub_frontend; flutter analyze; flutter test
# Firestore rules in the emulator (needs Java), and the backend's Firestore
# adapter against the same emulator:
cd firestore_rules_test; npm install; npm test
npx firebase emulators:exec --only firestore --project demo-rummikub "cd ../../project_rummikub_backend && pytest tests/test_firestore_store.py"
```

The move agent has its own tests and timing tests (EVALUATION.md, sections 2
and 3):

```powershell
cd project_rummikub_backend; python bench_solve_route.py; cd ..          # times POST /solve, checks every answer
cd project_rummikub_backend\agent\greedy
python -m unittest test_rummikub_greedy -v                               # the agent's tests
python bench_rummikub_greedy.py                                          # the agent's timing test
```

## Configuration reference

Secrets are passed only through the environment or `--dart-define`. Never
write them to a file.

### Backend environment variables

| Variable | Default | Effect |
|---|---|---|
| `DETECTOR_WEIGHTS` | unset | Path to the detector `best.pt`. Required by `/vision/workflow` (503 without it). |
| `CLS_WEIGHTS` | unset | Path to the classifier `best.pt`. Required by `/vision/workflow` (503 without it). |
| `MIN_CLS_CONF` | `0.35` | Below this classifier confidence a tile is labelled `Unknown`, and the app drops it. |
| `PORT` | `8080` | Port the Docker image listens on (Cloud Run sets it). Run by hand, the server takes the port from `--port`; this guide uses 8000. |
| `FIREBASE_PROJECT_ID` | `rummikub-solver-360e1` | Firebase project whose ID tokens are accepted and whose Firestore holds the scores. |

The solver has no settings. Its 3-second limit is fixed inside the move agent
(`TIME_LIMIT_SECONDS` in `project_rummikub_backend/agent/greedy/rummikub_greedy.py`);
`solver.py` adds no limit of its own. When the limit is reached, the `/solve`
answer has `"timed_out": true`.

### Flutter `--dart-define`s

| Define | Default | Effect |
|---|---|---|
| `SOLVER_URL` | derived | Full `/solve` URL. `/vision/workflow` is derived from it. |
| `SOLVER_HOST` | `127.0.0.1` (`10.0.2.2` on the Android emulator) | Host of the backend on port 8000, e.g. your PC's LAN IP for a phone. |
| `VISION_URL` | derived | Override for the recognition endpoint only. |
| `VISION_CONFIDENCE_CUTOFF` | `0.15` | Detections below this confidence are dropped. |
| `VISION_LOW_CONFIDENCE` | `0.6` | Tiles below this classifier confidence are outlined with a `?`. |
| `VISION_DEBUG` | `false` | Shows the recognition summary and a button that downloads the exact JPEGs and JSON of the last recognition. |
| `SAMPLE_CHALLENGE` | `false` | Adds a sample to the community challenges, for a preview only. It is never sent, scored or saved. |
| `GOOGLE_CLIENT_ID` | unset | OAuth client id for Google sign-in; only desktop builds need it. |

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| "Could not reach the solver at 127.0.0.1" | Backend not running, or the app targets another host. Start it, or pass `SOLVER_URL`/`SOLVER_HOST`. |
| "Tile recognition is not configured: set ..." | The backend has no vision weights (`DETECTOR_WEIGHTS`, `CLS_WEIGHTS`). Set them, or use manual entry. |
| "Camera access is turned off for this app" | Permission was denied once. Allow it in the device settings, or use Gallery. |
| "No tiles were recognized in either photo" | Blurry or dark photo, or the wrong backend mode. Retake closer and in good light. |
