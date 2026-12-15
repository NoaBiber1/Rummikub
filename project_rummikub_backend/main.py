import base64
import logging
import os
import threading
import time
from contextlib import asynccontextmanager
from typing import Any, Optional

from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

# Local two-stage pipeline (detector + classifier).  Imported lazily so the
# server still starts when ultralytics / opencv are not installed.
try:
    from local_pipeline import recognize as _local_recognize
    from local_pipeline import warm_up as _warm_up_pipeline
    _LOCAL_PIPELINE_AVAILABLE = True
except ImportError:
    _LOCAL_PIPELINE_AVAILABLE = False

import score_store
from auth import require_uid
from models import (
    ArenaSubmitRequest,
    ArenaSubmitResponse,
    GameState,
    SolveRequest,
    SolveResponse,
)
from score_records import ChallengeNotFound, backfill_leaderboard, record_solve, submit_arena_attempt
from score_store import StoreUnavailable
from solution_steps import compute_solution_steps
from solver import solve_rummikub
from validator import validate_board, validate_tile_counts, validate_tile_ids
from vision_grouping import GroupingOptions, group_vision_detections

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

# One photo per request: a phone photo, re-encoded by the app when it is over
# 1920 px, as base64. Cloud Run itself refuses anything over 32 MB.
MAX_BODY_BYTES = int(os.environ.get("MAX_BODY_BYTES", 15 * 1024 * 1024))

# ultralytics models are not safe to share between threads: one recognition
# at a time, off the event loop so /solve and /health still answer meanwhile.
_recognize_lock = threading.Lock()


def _backfill_leaderboard() -> None:
    """Fill the SCRUM-141 leaderboard fields of players from before it, once.

    Runs in the background at startup, so nobody has to run a script after a
    deploy. ``backfill_leaderboard`` is safe to repeat and to run on several
    instances at once, and does nothing after its first full run. Without
    score storage (a local run without credentials) it just logs and stops.
    """
    try:
        filled = backfill_leaderboard(score_store.get_store())
        if filled:
            logger.info("Leaderboard: filled the fields of %d earlier players", filled)
    except Exception as error:  # never stops the server
        logger.warning("Leaderboard backfill skipped: %s", error)


@asynccontextmanager
async def lifespan(_: FastAPI):
    if os.environ.get("LEADERBOARD_BACKFILL", "1") != "0":
        threading.Thread(target=_backfill_leaderboard, name="leaderboard-backfill", daemon=True).start()
    # Cloud Run sets PRELOAD_MODELS (see the Dockerfile): the models load while
    # the instance starts, not during the first user's recognition.
    if (
        os.environ.get("PRELOAD_MODELS") == "1"
        and _LOCAL_PIPELINE_AVAILABLE
        and os.environ.get("DETECTOR_WEIGHTS")
        and os.environ.get("CLS_WEIGHTS")
    ):
        start = time.perf_counter()
        await run_in_threadpool(_warm_up_pipeline)
        logger.info("Vision models loaded in %.1f s", time.perf_counter() - start)
    yield


app = FastAPI(title="Rummikub Solver API", lifespan=lifespan)

# Hosted web reaches the API through Firebase Hosting (same origin); local web
# dev serves the app from another port. The app sends its Firebase ID token in
# the Authorization header, not cookies, so credentials stay off (they are not
# allowed with "*" anyway).
app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        origin.strip()
        for origin in os.environ.get("CORS_ORIGINS", "*").split(",")
        if origin.strip()
    ],
    allow_credentials=False,
    allow_methods=["GET", "POST"],
    allow_headers=["*"],
)


@app.middleware("http")
async def limit_body_size(request: Request, call_next):
    length = request.headers.get("content-length")
    if length is not None and length.isdigit() and int(length) > MAX_BODY_BYTES:
        return JSONResponse(
            status_code=413,
            content={"detail": f"Request body over {MAX_BODY_BYTES // (1024 * 1024)} MB."},
        )
    return await call_next(request)


STORE_UNAVAILABLE = "Score storage is unavailable, try again."


@app.exception_handler(StoreUnavailable)
async def store_unavailable_handler(request: Request, exc: StoreUnavailable) -> JSONResponse:
    logger.error("Firestore unavailable on %s %s: %s", request.method, request.url.path, exc)
    return JSONResponse(status_code=503, content={"detail": STORE_UNAVAILABLE})


@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception) -> JSONResponse:
    logger.exception("Unhandled backend error on %s %s: %s", request.method, request.url.path, exc)
    return JSONResponse(
        status_code=500,
        content={"detail": "Internal Server Error"},
    )


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/solve", response_model=SolveResponse)
def solve(request: SolveRequest, uid: str = Depends(require_uid)) -> SolveResponse:
    game_state = GameState(board=request.board, rack=request.rack)
    for is_valid, error_message in (
        validate_board(game_state.board),
        validate_tile_ids(game_state),
        validate_tile_counts(game_state),
    ):
        if not is_valid:
            raise HTTPException(status_code=400, detail=error_message)

    # execution_time_ms covers the search and the steps of every move. The
    # time limit itself is enforced inside the agent, not here.
    start = time.perf_counter()
    moves, timed_out = solve_rummikub(game_state, first_meld=request.first_meld)
    for move in moves:
        move.solution_steps = compute_solution_steps(
            game_state.board, game_state.rack, move.board
        )
    elapsed_ms = int((time.perf_counter() - start) * 1000)

    record = None
    if request.record:
        # The move matters more than the score: when storage is down (or a
        # local run has no Google credentials) the solve still answers, with
        # no record, and the app says the game was not saved.
        try:
            record = record_solve(
                score_store.get_store(),
                uid,
                game_state,
                moves,
                timed_out=timed_out,
                first_meld=request.first_meld,
            )
        except StoreUnavailable as exc:
            logger.warning("Solve not recorded, score storage unavailable: %s", exc)

    return SolveResponse(
        original_state=game_state,
        moves=moves,
        moves_count=len(moves),
        timed_out=timed_out,
        is_valid=True,
        execution_time_ms=elapsed_ms,
        record=record,
    )


@app.post("/arena/submit", response_model=ArenaSubmitResponse)
def arena_submit(
    request: ArenaSubmitRequest, uid: str = Depends(require_uid)
) -> ArenaSubmitResponse:
    """Score one Arena attempt on the server and record it.

    The board is checked against the challenge stored in ``global_arena`` (legal
    sets, no board tile removed, only this rack's tiles, the 30-point opening
    when the challenge is a first meld). A rejected board writes nothing.
    """
    try:
        return submit_arena_attempt(score_store.get_store(), uid, request.challenge_id, request.board)
    except ChallengeNotFound as error:
        raise HTTPException(status_code=404, detail=str(error)) from error
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error)) from error


def _decode_image_bytes(image: dict) -> Optional[bytes]:
    value = image.get("value")
    image_type = str(image.get("type") or "").lower()
    if not isinstance(value, str) or not value:
        return None
    if value.startswith("data:") and "," in value[:80]:
        value = value.split(",", 1)[1]
    if image_type in {"", "base64", "jpeg", "jpg", "png"}:
        try:
            return base64.b64decode(value, validate=False)
        except (ValueError, TypeError):
            return None
    return None


@app.post("/vision/workflow", dependencies=[Depends(require_uid)])
async def vision_workflow(request: Request) -> JSONResponse:
    """Tile detection and classification endpoint.

    Runs the local two-stage pipeline (YOLO detector + YOLO classifier) from
    ``DETECTOR_WEIGHTS`` and ``CLS_WEIGHTS``; without both it answers 503.

    The response shape is a Roboflow-style
    ``{"image": {...}, "predictions": [...]}`` dict so that ``vision_grouping.py``
    and the Flutter app do not need to change.
    """
    if not _LOCAL_PIPELINE_AVAILABLE:
        raise HTTPException(
            status_code=503,
            detail="Tile recognition is unavailable: ultralytics / opencv are not installed.",
        )
    missing = [name for name in ("DETECTOR_WEIGHTS", "CLS_WEIGHTS") if not os.environ.get(name)]
    if missing:
        raise HTTPException(
            status_code=503,
            detail=f"Tile recognition is not configured: set {' and '.join(missing)}.",
        )

    content_type = request.headers.get("content-type", "")
    if "multipart/form-data" in content_type:
        # Flutter sends the image as a multipart file upload.
        form = await request.form()
        file_field = form.get("file") or next(iter(form.values()), None)
        if file_field is None:
            raise HTTPException(status_code=400, detail="No file field in multipart form.")
        image_bytes = await file_field.read()
    elif "application/json" in content_type:
        # JSON path: base64-encoded image in the Roboflow Workflow body shape.
        payload = await request.json()
        inputs = payload.get("inputs")
        image = (inputs.get("image") if isinstance(inputs, dict) else None) or payload.get("image")
        if not isinstance(image, dict):
            raise HTTPException(status_code=400, detail="Missing image input.")
        image_bytes = _decode_image_bytes(image)
        if image_bytes is None:
            raise HTTPException(status_code=400, detail="Could not decode image bytes.")
    else:
        # Raw bytes fallback.
        image_bytes = await request.body()
    try:
        result = await run_in_threadpool(_recognize_serially, image_bytes)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return JSONResponse(content=result)


def _recognize_serially(image_bytes: bytes) -> dict:
    with _recognize_lock:
        return _local_recognize(image_bytes)


@app.post("/vision/group", dependencies=[Depends(require_uid)])
def vision_group(payload: dict) -> dict[str, Any]:
    """Group a Roboflow response without changing the workflow proxy contract.

    The request may be a workflow response directly, or
    ``{"response": <workflow response>, "options": {...}}``. Supported options
    are ``image_height``, ``rack_boundary_y``, ``rack_bottom_fraction``,
    ``row_tolerance``, and ``pitch_tolerance``.
    """
    raw_options = payload.get("options", {})
    if not isinstance(raw_options, dict):
        raise HTTPException(status_code=400, detail="options must be an object.")
    allowed = {
        "image_height",
        "rack_boundary_y",
        "rack_bottom_fraction",
        "row_tolerance",
        "pitch_tolerance",
    }
    unknown = set(raw_options) - allowed
    if unknown:
        raise HTTPException(
            status_code=400,
            detail=f"Unknown grouping options: {', '.join(sorted(unknown))}.",
        )
    try:
        options = GroupingOptions(
            **{
                key: float(value) if value is not None else None
                for key, value in raw_options.items()
            }
        )
    except (TypeError, ValueError) as error:
        raise HTTPException(
            status_code=400, detail="Grouping options must be numeric."
        ) from error
    if not 0 <= options.rack_bottom_fraction <= 1:
        raise HTTPException(
            status_code=400, detail="rack_bottom_fraction must be between 0 and 1."
        )
    if options.row_tolerance <= 0 or options.pitch_tolerance < 0:
        raise HTTPException(
            status_code=400,
            detail="row_tolerance must be positive and pitch_tolerance non-negative.",
        )
    source = payload.get("response", payload)
    return group_vision_detections(source, options=options)


if __name__ == "__main__":
    import uvicorn

    uvicorn.run("main:app", host="0.0.0.0", port=8000, reload=True)
