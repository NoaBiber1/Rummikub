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

Vision setup:

- The backend runs the local detector and classifier, so recognition needs
  both weight files on this PC. `run_demo.ps1` and
  `run_dev.ps1` use the pair the cloud runs by default (`-Classifier
  classify_v2\best.pt`, `-Detector detect\best.pt`, measured best in
  EVALUATION.md); pass `-Classifier classify\best.pt` for the earlier
  classifier or `-Detector runs\detect_v2\best.pt` for the fine-tuned one.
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
4. **Solve** → the result screen shows:
   - the tiles placed from the rack, highlighted;
   - the board after and before the move;
   - the solve time.

   The game is saved to **History**.
5. Back twice → both photos are still on the capture screen. Retake just one
   of them, or tap **Start over**.

**Enter tiles manually** skips the camera. **Community challenge** replays
solver puzzles from other players (from Firestore; the app scores the attempt).
**Leaderboard** ranks players by tiles dropped.

On the correction screen, tiles the recognizer was unsure of (below
`VISION_LOW_CONFIDENCE`) are outlined with a `?`; **Review N uncertain tiles**
steps through them, and the photo button in the app bar shows both photos with
each tile's box. When the backend returns ranked `alternatives`, the result
screen offers **Move 1 / 2 / 3**.

## Running the parts by hand

Backend (from `project_rummikub_backend/`):

```powershell
$env:CLS_WEIGHTS = "$PWD\..\classify\best.pt"      # optional: local vision
$env:DETECTOR_WEIGHTS = "$PWD\..\detect\best.pt"   # optional: local detector too
uvicorn main:app --port 8000
```

Quick check:

```bash
curl http://127.0.0.1:8000/health
curl -X POST http://127.0.0.1:8000/solve -H "Content-Type: application/json" \
  -d '{"board":[{"id":"reds","type":"RUN","tiles":[{"id":"r7","color":"RED","value":7},{"id":"r8","color":"RED","value":8},{"id":"r9","color":"RED","value":9}]}],"rack":[{"id":"r10","color":"RED","value":10}]}'
```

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
| `PORT` | `8000` | Port in the Docker image (Cloud Run sets it). |

The solver has no settings. Its 5-second limit is fixed in `solver.py`
(`TIME_LIMIT_SECONDS`).

### Flutter `--dart-define`s

| Define | Default | Effect |
|---|---|---|
| `SOLVER_URL` | derived | Full `/solve` URL. `/vision/workflow` is derived from it. |
| `SOLVER_HOST` | `127.0.0.1` (`10.0.2.2` on the Android emulator) | Host of the backend on port 8000, e.g. your PC's LAN IP for a phone. |
| `VISION_URL` | derived | Override for the recognition endpoint only. |
| `VISION_CONFIDENCE_CUTOFF` | `0.15` | Detections below this confidence are dropped. |
| `VISION_LOW_CONFIDENCE` | `0.6` | Tiles below this classifier confidence are outlined for review. |
| `VISION_DEBUG` | `false` | Shows the recognition summary and a button that downloads the exact JPEGs and JSON of the last recognition. |
| `GOOGLE_CLIENT_ID` | unset | OAuth client id for Google sign-in; only desktop builds need it. |

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| "Could not reach the solver at 127.0.0.1" | Backend not running, or the app targets another host. Start it, or pass `SOLVER_URL`/`SOLVER_HOST`. |
| "Tile recognition is not configured: set ..." | The backend has no vision weights (`DETECTOR_WEIGHTS`, `CLS_WEIGHTS`). Set them, or use manual entry. |
| "Camera access is turned off for this app" | Permission was denied once. Allow it in the device settings, or use Gallery. |
| "No tiles were recognized in either photo" | Blurry or dark photo, or the wrong backend mode. Retake closer and in good light. |
