# Deploying

The backend runs on Cloud Run as the service `rummikub-backend` in
`europe-west1`, in the Firebase project `rummikub-solver-360e1`. Firebase
Hosting serves the web app and forwards `/solve`, `/vision/**` and
`/arena/**` to that service (rewrites in `Project-Rummikub_frontend/firebase.json`). The hosted app
calls its own origin, so it needs no URL settings and no CORS. Phone builds
call the same Hosting URL.

`deploy.ps1` at the repo root does the deploy. It reads the service name and
region from `firebase.json`.

## One-time setup

1. Install the Google Cloud CLI (https://cloud.google.com/sdk/docs/install)
   and sign in:

   ```powershell
   gcloud auth login
   gcloud config set project rummikub-solver-360e1
   ```

2. The project needs a billing account (the Firebase Blaze plan). Cloud Run
   will not deploy without one. With `-MinInstances 0` an idle service costs
   nothing, and normal use stays inside the free tier.

3. Enable the APIs that a deploy from source uses:

   ```powershell
   gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com
   ```

4. For `-Hosting`: the Firebase CLI (`npm install -g firebase-tools`, then
   `firebase login`) and Flutter.

5. The backend writes scores to Firestore (SCRUM-96), so the service account
   Cloud Run runs as needs the Cloud Datastore User role. With the default
   Compute Engine service account:

   ```powershell
   gcloud projects add-iam-policy-binding rummikub-solver-360e1 `
       --member serviceAccount:114010132422-compute@developer.gserviceaccount.com `
       --role roles/datastore.user
   ```

   Without it, `/arena/submit` answers 503 ("Score storage is unavailable,
   try again.") and solves are shown but never saved.

## Deploy

```powershell
.\deploy.ps1 -DryRun          # print what it would do
.\deploy.ps1                  # backend only
.\deploy.ps1 -Hosting         # backend, then the web app
.\deploy.ps1 -Hosting -SkipBackend   # web app only
```

The backend deploy:

- copies the weights into `project_rummikub_backend/weights/` and prints
  their SHA-256, which you can match against the manifest from
  `tools/backup_weights.ps1`;
- runs `gcloud run deploy --source`, which builds the Dockerfile in Cloud
  Build and starts a new revision (4 vCPU with CPU boost at start-up, 2 GiB,
  at most 8 requests at a time per instance, a 120 s request timeout, at
  most 3 instances);
- deletes the staged weights again, even when the deploy fails;
- checks `/health` on the new service.

With `-Hosting` it then builds the web app, deploys it to Firebase Hosting
together with the Firestore rules and indexes, and posts an empty game without a token to
`https://rummikub-solver-360e1.web.app/solve`: the backend's own 401 ("Missing
Firebase ID token.") shows that the rewrite reaches it.

Deploy the backend and the app together (`-Hosting`): the new rules stop the
app's own score writes, and the new backend refuses calls without a token, so
an old app build cannot save scores against them. Phone builds need a rebuild
too.

The default weights are `detect\best.pt` with `classify_v3\best.pt`, the pair
EVALUATION.md §1d measured best on our own tile set. Pass `-Detector` / `-Classifier` (paths
relative to the repo root) to deploy others.

The image pins Python 3.12, CPU-only torch 2.14.1 and ultralytics 8.4.173,
the versions the vision numbers in EVALUATION.md were measured with, and
`highspy` 1.15.1 (the HiGHS solver of the move agent), the version its
numbers were measured with. Change them together with a fresh measurement.

The image holds the backend folder without what `.dockerignore` lists: the
backend's tests and `bench_solve_route.py`, and the agent's tests, timing
test, test positions and test-only helpers. Of the agent it holds
`agent/greedy_advisor.py`, the modules it loads from `agent/greedy` and the
two agent documents.

## Speed

Tile recognition, measured in the image with Docker's CPU limits (Windows
host, so noisy), on a board photo with 84 tiles and a rack photo with 19,
both sent at once as the app does. These numbers were in this document on
2026-11-27 (its date in the repository; the measurement date was not
recorded) and **were not measured again on 2026-12-08**:

| CPUs | Board + rack, warm (median of 3) |
|---|---|
| 2 | 6.9 s |
| 4 | 3.6 s |

`/solve` is much faster than recognition. Measured on 2026-12-08 in a
`python:3.12-slim` container with the image's pinned requirements and
Docker's CPU limits (same Windows host), on 200 varied game states, one
request each (`python bench_solve_route.py --states 200`): with 4 CPUs a
request took 64 ms on average and 485 ms at most, with 2 CPUs 68 ms on
average and 428 ms at most.

Recognitions run one at a time per instance (the models are not
thread-safe), so with more users at once Cloud Run starts more instances, up
to `-MaxInstances`. Several `/solve` requests can run at the same time on one
instance; they share its CPUs, so each gets slower. A search that reaches the
agent's 3-second limit returns what it has found, and the answer then has
`"timed_out": true`.

## Demo day

A cold instance takes about 20 s to start (measured locally: 18 s, of which
9 s is loading the models; in this document since 2026-11-27, not measured
again on 2026-12-08) before it takes requests. On demo day, keep one instance warm:

```powershell
.\deploy.ps1 -MinInstances 1
```

An idle warm instance is billed, so afterwards set it back to zero:

```powershell
gcloud run services update rummikub-backend --region europe-west1 --min-instances 0
```

## Phone builds

Point the app at the Hosting URL:

```powershell
cd Project-Rummikub_frontend
flutter build apk --dart-define=SOLVER_URL=https://rummikub-solver-360e1.web.app/solve
```

Recognition goes to `/vision/workflow` next to it.

## When something goes wrong

```powershell
gcloud run services logs read rummikub-backend --region europe-west1 --limit 50
gcloud run revisions list --service rummikub-backend --region europe-west1
# Send all traffic back to an earlier revision:
gcloud run services update-traffic rummikub-backend --region europe-west1 --to-revisions REVISION=100
```

- **The build fails with "weights/... are missing":** the image was built
  without `deploy.ps1`. Always deploy through the script.
- **Recognition answers 503:** the weights env vars are not set; the
  Dockerfile sets them, so this means the image is not the one from the
  Dockerfile.
- **413 from `/vision/workflow`:** the photo is over `MAX_BODY_BYTES` (15 MB).

## Security

The service is public (`--allow-unauthenticated`): Firebase Hosting rewrites
need that. Every route except `/health` checks a Firebase ID token
(`Authorization: Bearer <token>`, verified with the Firebase Admin SDK in
`auth.py`) and answers 401 without a valid one, so only signed-in players
can call `/solve`, `/vision/**` and `/arena/submit`. `--max-instances 3` caps
what a signed-in caller can cost.

Scores are written only by the backend, with admin credentials: `/solve` with
`record: true` saves the game, publishes the challenge and credits the
leaderboard, and `/arena/submit` scores an attempt against the stored
challenge. `firestore.rules` denies the app those writes (checked in the
emulator by `Project-Rummikub_frontend/firestore_rules_test`).

## Server settings

Set with `gcloud run services update ... --update-env-vars NAME=value`.

| Variable | Default | Effect |
|---|---|---|
| `DETECTOR_WEIGHTS`, `CLS_WEIGHTS` | set by the Dockerfile | The models in the image. |
| `PRELOAD_MODELS` | `1` in the image, unset locally | Load both models at startup, not on the first recognition. |
| `MAX_BODY_BYTES` | 15 MB | Larger requests get 413. |
| `CORS_ORIGINS` | `*` | Comma-separated origins. Credentials are never allowed. |
| `MIN_CLS_CONF` | `0.35` | Classifier cutoff (see DEMO.md). |
