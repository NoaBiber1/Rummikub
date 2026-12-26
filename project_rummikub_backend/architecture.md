# Backend Architecture

This file describes only the server. For the whole system, see the [global architecture](../architecture.md). For the app, see the [frontend architecture](../Project-Rummikub_frontend/architecture.md).

## 1. What the backend does

The backend has three jobs:

1. **Recognize tiles** in a photo.
2. **Find the best moves** for a position.
3. **Check and save** games, challenges and scores.

It is written in Python with **FastAPI**, a library for building web servers. It runs in a container (a package with the program and everything it needs) on Google Cloud Run.

## 2. Folder structure and layers

| File or folder | Responsibility |
|---|---|
| `main.py` | Receives requests and calls the other parts |
| `auth.py`, `firebase_app.py` | Check the sign-in token |
| `models.py` | Shapes of the data in requests and answers |
| `validator.py` | Rummikub rules |
| `local_pipeline.py` | Tile recognition |
| `solver.py` | Connects the server to the move solver |
| `agent/` | The move solver itself |
| `solution_steps.py` | Turns a move into steps a player can follow |
| `challenge_scoring.py`, `score_records.py` | Rules for scores, and what to save |
| `score_store.py` | The only file that talks to Firestore |
| `vision_grouping.py` | Groups tiles into sets. **Not used by the app**, which does this itself |
| `tests/` | Automatic tests |

The code is divided into layers. Each layer has one job, so it can be tested alone.

```mermaid
flowchart TD
    Req([Request]) --> Main[main.py: routes]
    Main --> Auth[auth.py: who is it?]
    Main --> Val[validator.py: is it legal?]
    Main --> Vision[local_pipeline.py: recognition]
    Main --> Solver[solver.py: conversion]
    Solver --> Agent[agent: find moves]
    Main --> Records[score_records.py: scores]
    Records --> Store[score_store.py]
    Store --> DB[(Firestore)]
```

## 3. Endpoints

An **endpoint** is an address on the server that does one job.

| Endpoint | Purpose | Token needed | Used by the app |
|---|---|---|---|
| `GET /health` | Shows that the server is running | No | No, only by scripts |
| `POST /vision/workflow` | Finds and reads the tiles in one photo | Yes | Yes |
| `POST /solve` | Finds the best moves, and can save the game | Yes | Yes |
| `POST /arena/submit` | Checks and saves a challenge attempt | Yes | Yes |
| `POST /vision/group` | Groups recognized tiles into sets | Yes | **No** |

`/vision/workflow` is an asynchronous function: it can wait for the upload without blocking other requests. FastAPI runs the other routes in threads.

## 4. Request and answer formats

The app, the server and the database use the same three shapes:

```json
{
  "tile": {"id": "r7", "color": "RED", "value": 7},
  "set": {"id": "reds", "type": "RUN", "tiles": ["...tiles"]},
  "game state": {"board": ["...sets"], "rack": ["...tiles"]}
}
```

- `color` is `RED`, `BLUE`, `BLACK`, `YELLOW` or `JOKER`.
- `value` is 1 to 13, or 0 for a joker.
- `type` is `RUN`, `GROUP` or `INVALID`.

### `POST /solve`

The request is a game state with two optional fields:

- `first_meld`: true if the player has not made a first move yet, so the 30-point rule applies.
- `record`: true if the server should save the game. The app always sends true.

Example: the board has red 7-8-9, and the rack has red 10 and blue 2. This is the answer, with the unchanged parts shortened:

```json
{
  "original_state": "...the position that was sent",
  "moves": [
    {
      "id": 1,
      "tiles_used_from_rack": 1,
      "value_sum": 10,
      "board": ["...the run red 7-8-9-10"],
      "remaining_rack": ["...blue 2"],
      "solution_steps": [
        {
          "stepIndex": 0,
          "type": "PLACE_FROM_RACK",
          "sourceSetId": null,
          "targetSetId": "reds",
          "tiles": ["...red 10"],
          "description": "Place Red 10 from your rack onto the run [Red 7, Red 8, Red 9]"
        }
      ]
    }
  ],
  "moves_count": 1,
  "timed_out": false,
  "is_valid": true,
  "execution_time_ms": 3,
  "record": null
}
```

- `moves` has 0 to 5 moves. Move 1 is the best.
- `value_sum` is the sum of the played tiles. A joker counts as 30.
- `timed_out` is true if the search reached its time limit. Then there may be better moves. An empty list with `timed_out: true` means "no move found in time", not "no move exists".
- `record` says what was saved. It is `null` if nothing was saved.

### `POST /vision/workflow`

The request contains one photo as base64 text (a way to write a file as text):

```json
{"inputs": {"image": {"type": "base64", "value": "..."}}}
```

The answer contains the photo size and a list called `predictions`. Each prediction is one tile:

- `x`, `y`, `width`, `height`: the center and size of its box;
- `confidence`: how sure the first model is that this is a tile;
- `class`: the tile, such as `Red7`, `Orange4` or `Joker`. "Orange" is the app's yellow;
- `class_confidence`: how sure the second model is.

### `POST /arena/submit`

The request has a `challenge_id` and the player's `board`. The main fields in the answer are `tiles_placed`, `algorithm_score` (the solver's tiles), `beat_algorithm`, `points_added` and `practice`.

## 5. Tile recognition

Recognition has two stages (`local_pipeline.py`). Both use YOLO11 models that we trained.

1. **Find.** The first model, the **detector**, draws a box around each tile. It does not know which tile it is.
2. **Read.** Each box is cut out with a 5% margin on each side and resized to 224×224 pixels. The second model, the **classifier**, chooses one of 53 classes: 13 numbers in 4 colors, plus the joker.

If the classifier is less than 35% sure, the tile is named `Unknown`.

**Photos of a full table.** On such a photo the tiles are very small, and the detector can mix up tiles that touch. The first pass measures the tile size. If the tiles are too small, the photo is cut into overlapping windows and the detector runs again on each window. Then the results are joined. In our test on one photo of a full table, together with sending larger photos, this raised the correct tiles from 65 to 72 out of 81 ([EVALUATION.md](../EVALUATION.md), section 1c).

Only one photo is processed at a time on each copy of the server, because the models are not safe to share between threads.

## 6. The move solver

### What it looks for

The solver finds the move that plays the most rack tiles **this turn**. If two moves play the same number of tiles, the higher value sum wins. It does not plan future turns. This is why the code calls it a **greedy** solver.

A move may break and rebuild sets on the board. The position must be legal only at the end of the turn, and every tile that was on the board must stay there.

### Why integer programming

The original plan was a backtracking search. We dropped it early because it was not a good solution for our problem. Finding the best move for the current turn means getting the most tiles while following exact rules, and integer programming (ILP), solved with the HiGHS library, fits this task best.

### How it works

Integer programming needs three things:

1. **Unknowns that are whole numbers.** For every possible set: how many copies of it are on the table? For every rack tile: is it played (1) or kept (0)?
2. **Rules.** The tiles in the chosen sets must be exactly the board tiles plus the played rack tiles.
3. **A score to make as high as possible.** Each played tile gives 1000 points plus its value. All the tiles together are worth less than 1000, so playing one more tile is always better than playing higher numbers.

There are 185 possible sets without jokers: all groups, and runs of 3 to 5 tiles. A longer run can always be cut into these pieces, and the pieces are joined again at the end. Jokers are extra unknowns that can replace any tile in a set.

### A small example

The board has red 5-6-7. The rack has red 4, red 8 and blue 9.

- These tiles can form six runs: 4-5-6, 5-6-7, 6-7-8, 4-5-6-7, 5-6-7-8 and 4-5-6-7-8.
- Blue 9 fits in none of them, so it stays in the rack.
- Red 5, 6 and 7 must stay on the table, and there is only one of each. So only one run that contains all three can be chosen.

| Chosen run | Rack tiles played | Score |
|---|---|---|
| 5-6-7 | none | 0 |
| 4-5-6-7 | red 4 | 1004 |
| 5-6-7-8 | red 8 | 1008 |
| **4-5-6-7-8** | **red 4 and red 8** | **1004 + 1008 = 2012** |

The best answer is 4-5-6-7-8. To find the second-best move, the solver adds a rule that forbids the first answer, and solves again. It does this until it has 5 moves or no moves are left. Here it finds three: both tiles, then red 8 alone, then red 4 alone.

### Around the search

- **Time limit.** The whole search stops within 3 seconds (`TIME_LIMIT_SECONDS` in `agent/greedy/rummikub_greedy.py`). It returns the moves found so far and marks the answer as `timed_out`. Such an answer is not proven to be the best possible.
- **Keeping sets.** After the search, a small step rearranges each result to keep sets that were already on the table, so the player has less to move. It does not change which tiles are played.
- **Conversion.** The solver knows only colors and numbers. `solver.py` changes its answer back into the real tiles with their IDs.
- **Final check.** Every move is checked again. A move that breaks a rule is not returned, and an error is logged.

More details are in [HOW_IT_WORKS.md](agent/greedy/HOW_IT_WORKS.md).

## 7. Data storage

All data is in **Cloud Firestore**, a database that stores JSON-like documents in collections.

| Collection | What it stores | When it is written | Written by |
|---|---|---|---|
| `users` | Name and leaderboard totals | At first sign-in, on a name change, after a challenge result changes the totals | App (name), server (totals) |
| `users/{uid}/positions` | Positions the player already solved with Solve | On every saved solve | Server |
| `games_history` | Games: before, after, tiles played, steps | On every saved solve or challenge attempt | Server |
| `global_arena` | Challenges: starting position and the solver's result | On a solve that plays at least one tile | Server |
| `arena_attempts` | Every challenge attempt | On `/arena/submit` | Server |
| `vision_corrections` | Recognized tiles, corrected tiles, boxes and correction time | After a solve that started from photos | App |
| `meta` | A note that an old data update has finished | Once | Server |

Related changes are saved in one **transaction**: either all of them are saved, or none.

**Challenges.** If the same position is solved again, the better result is kept. A solution from a search that ran out of time is also published. This is our policy: we publish the best solution the solver found, even though it is not proven to be the best possible. If the search ran out of time and found no move, nothing is saved.

**Leaderboard.** A player gets points only for beating the solver. The points are the tiles placed in that attempt, and each challenge counts once, with the player's best win. If the player already solved the same position with Solve, the attempt is practice and gives no points.

## 8. Authentication

Authentication means checking who the user is.

1. The player signs in through Firebase in the app.
2. Firebase gives the app an **ID token**. This is a JWT: a signed text that says who the user is and expires after about an hour.
3. The app sends the token with every request.
4. `auth.py` checks the signature with Google's public keys, using the Firebase Admin library.
5. The server takes the user ID from the token, never from the request body. So a user cannot pretend to be someone else.

The rules in `Project-Rummikub_frontend/firestore.rules` protect the database itself. They stop the app from writing games, challenges or scores.

## 9. Error handling

| Code | Meaning | Example |
|---|---|---|
| 400 | The request is readable but not legal | An illegal set, three copies of one tile, an unreadable photo |
| 401 | The sign-in token is missing or not valid | The user is signed out |
| 404 | The challenge does not exist | It was deleted |
| 413 | The request is too large | A photo request over 15 MB |
| 422 | The JSON has the wrong shape | A missing field or an unknown color |
| 500 | An unexpected error | Details go to the server log, not to the user |
| 503 | A needed service is not available | The model files are missing, or the database cannot be reached |

One special case: if the database is not available during `/solve`, the server still returns the moves, with `record: null`. The player gets the answer, and the app says that the game was not saved.

## 10. Configuration, running and tests

The server reads its settings from environment variables. These are the main ones:

| Variable | Purpose |
|---|---|
| `DETECTOR_WEIGHTS`, `CLS_WEIGHTS` | Paths to the two model files. Without them recognition answers 503, but solving still works |
| `MIN_CLS_CONF` | Below this confidence a tile is `Unknown` (default 0.35) |
| `MAX_BODY_BYTES` | Largest request size (default 15 MB) |
| `PRELOAD_MODELS` | Set to 1 to load the models when the server starts |

Run and test, from `project_rummikub_backend/`:

```bash
pip install -r requirements-dev.txt
uvicorn main:app --reload --port 8000
pytest
python bench_solve_route.py
```

The last command measures the speed of `/solve` and checks every answer. The solver also has its own tests in `agent/greedy/`. Deployment is described in [DEPLOY.md](../DEPLOY.md).
