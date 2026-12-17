# System Architecture & Development Guidelines: Rummikub Smart Assistant

## Context for AI Agent
You are an Expert Full-Stack Developer and Algorithm Engineer assisting a team of 3 Computer Science students in building their final capstone project. 
The deadline is extremely tight (~1 month). You must prioritize speed of delivery, clean architecture, Separation of Concerns, robust type-checking, and avoiding over-engineering. Do NOT suggest complex DevOps pipelines or intricate UI animations for the MVP.

## 1. Project Overview & Constraints
*   **Goal:** Build a mobile app that takes pictures of a Rummikub board and rack, recognizes the tiles, allows manual user correction, and calculates the optimal move to drop the maximum number of tiles from the rack to the board.
*   **Time Limit:** A solve MUST return within 3 seconds. The limit is enforced inside the move agent (`project_rummikub_backend/agent`), which gives its solver only the time that is left and returns the moves found so far when the time runs out. The response then says so in `timed_out`.
*   **UI Simplicity:** Do NOT implement complex Drag & Drop mechanics. Use a simple "Tap to Select -> Tap to Move" mechanism for grid interactions.

## 2. Tech Stack (Strictly Adhere)
*   **Frontend (Mobile):** Flutter (Dart) for iOS & Android. Use simple state management (Provider or Riverpod).
*   **Authentication:** Firebase Auth (Use `firebase_ui_auth` for zero-boilerplate UI).
*   **Backend & DB:** Firebase Firestore (NoSQL).
*   **Computer Vision:** Two local YOLO models served by the backend at `/vision/workflow`: a one-class tile detector, then a 53-class classifier of each tile crop (`local_pipeline.py`). The weights are files named by the `DETECTOR_WEIGHTS` and `CLS_WEIGHTS` environment variables. There is no hosted model: the Roboflow projects were deleted on 2026-11-03.
*   **Optimization Solver:** The greedy move agent in `project_rummikub_backend/agent`: an integer program solved by the HiGHS solver (Python library `highspy`). It is called from a lightweight FastAPI service deployed on Google Cloud Run.

## 3. Core Data Models (JSON Definitions)
All communication between Frontend, DB, and the Solver MUST use these exact structures.

### Tile Object
```json
{
  "id": "string (UUID)",
  "color": "string ('RED', 'BLUE', 'BLACK', 'YELLOW', 'JOKER')",
  "value": "int (1-13, or 0 for JOKER)"
}

Set Object (A valid run or group)
JSON
{
  "id": "string (UUID)",
  "type": "string ('RUN', 'GROUP', 'INVALID')",
  "tiles": ["Array of Tile Objects"]
}
Game State Object
JSON
{
  "board": ["Array of Set Objects"],
  "rack": ["Array of Tile Objects"]
}
4. API Contracts
A. Vision API (Python Endpoint: POST /vision/workflow)
Caller: Flutter Frontend, once for the board photo and once for the rack photo.

Input: one photo. As JSON: {"inputs": {"image": {"type": "base64", "value": "..."}}} (the shape of the old Roboflow Workflow request, with no API key). A multipart file upload and raw image bytes are accepted as well.

Output: {"image": {"width", "height"}, "predictions": [...]}. Each prediction is one tile: "x", "y" (centre of its box), "width", "height", "confidence" (of the detector), "class" (for example "Red7", "Orange4" or "Joker"; "Orange" is the app's YELLOW; "Unknown" when the classifier is less sure than MIN_CLS_CONF) and "class_confidence" (of the classifier).

Errors: 503 when the weights are not configured or the vision libraries are not installed; 400 when the image cannot be read; 413 when the request body is larger than MAX_BODY_BYTES.

On a photo of a whole board, where the tiles are small, the detector runs a second time on overlapping windows of the photo.

A second endpoint, POST /vision/group, turns such a response into board sets and a rack (vision_grouping.py). The app does this grouping itself and does not call it.

GET /health answers {"status": "ok"}.

Frontend Logic: Flutter maps the bounding boxes to the Game State Object based on spatial coordinates (y-axis for rows, x-axis for ordering).

B. Solver API (Python Endpoint: POST /solve)
Input: Game State Object JSON. One optional extra field, "first_meld" (boolean, default false): true while the player has not yet made the initial meld.

Input that cannot be solved is refused before the search, with a readable message in "detail":

422: the JSON is not a Game State Object (unknown color, value outside 0-13, missing field).

400: a set on the board is not a legal run or group (the message names the set), a tile id appears more than once, a JOKER has a value other than 0 or another tile has value 0, or the state holds more than two copies of a tile or more than two jokers.

Output: the best moves, best first, at most 5, and whether the search ran out of time.

JSON
{
  "original_state": "Game State Object (the request, echoed)",
  "moves": [
    {
      "id": "int (the rank: 1 is the best move, then 2, 3, ...)",
      "tiles_used_from_rack": "int (how many rack tiles the move plays)",
      "value_sum": "int (sum of the values of those tiles; a joker counts 30)",
      "board": ["Array of Set Objects (the table after this move)"],
      "remaining_rack": ["Array of Tile Objects (the rack after this move)"],
      "solution_steps": ["Array of step objects: how to get from the original board to this board"]
    }
  ],
  "moves_count": "int (number of entries in moves, 0 to 5)",
  "timed_out": "boolean (true: the 3-second limit was reached, so the result is partial)",
  "is_valid": true,
  "execution_time_ms": "int (time of the search, the conversion and the steps)"
}
Ranking: more tiles_used_from_rack first; between moves with the same count, the higher value_sum first. A move is the set of tiles taken from the rack, so no two moves play the same tiles. Every move has its own board, its own remaining_rack and its own solution_steps.

When no tile can be played, "moves" is an empty array and "moves_count" is 0. The app then shows original_state, unchanged, and tells the player to draw a tile.

timed_out: false means the search finished, so "moves" is the complete answer. true means the time limit was reached: there may be more moves or better moves than the ones returned. An empty "moves" with timed_out true does not mean that no tile can be played; it means that no move was found in time.

Example. Board: one run, red 7-8-9. Rack: red 10, red 11, blue 2. Two moves exist: play red 10 and red 11, or play red 10 alone.

JSON
{
  "original_state": {
    "board": [{"id": "reds", "type": "RUN", "tiles": [
      {"id": "r7", "color": "RED", "value": 7},
      {"id": "r8", "color": "RED", "value": 8},
      {"id": "r9", "color": "RED", "value": 9}]}],
    "rack": [
      {"id": "r10", "color": "RED", "value": 10},
      {"id": "r11", "color": "RED", "value": 11},
      {"id": "b2", "color": "BLUE", "value": 2}]
  },
  "moves": [
    {
      "id": 1,
      "tiles_used_from_rack": 2,
      "value_sum": 21,
      "board": [{"id": "reds", "type": "RUN", "tiles": [
        {"id": "r7", "color": "RED", "value": 7},
        {"id": "r8", "color": "RED", "value": 8},
        {"id": "r9", "color": "RED", "value": 9},
        {"id": "r10", "color": "RED", "value": 10},
        {"id": "r11", "color": "RED", "value": 11}]}],
      "remaining_rack": [{"id": "b2", "color": "BLUE", "value": 2}],
      "solution_steps": [{
        "stepIndex": 0, "type": "PLACE_FROM_RACK", "sourceSetId": null, "targetSetId": "reds",
        "tiles": [{"id": "r10", "color": "RED", "value": 10}, {"id": "r11", "color": "RED", "value": 11}],
        "description": "Place Red 10, Red 11 from your rack onto the run [Red 7, Red 8, Red 9]"}]
    },
    {
      "id": 2,
      "tiles_used_from_rack": 1,
      "value_sum": 10,
      "board": [{"id": "reds", "type": "RUN", "tiles": [
        {"id": "r7", "color": "RED", "value": 7},
        {"id": "r8", "color": "RED", "value": 8},
        {"id": "r9", "color": "RED", "value": 9},
        {"id": "r10", "color": "RED", "value": 10}]}],
      "remaining_rack": [
        {"id": "r11", "color": "RED", "value": 11},
        {"id": "b2", "color": "BLUE", "value": 2}],
      "solution_steps": [{
        "stepIndex": 0, "type": "PLACE_FROM_RACK", "sourceSetId": null, "targetSetId": "reds",
        "tiles": [{"id": "r10", "color": "RED", "value": 10}],
        "description": "Place Red 10 from your rack onto the run [Red 7, Red 8, Red 9]"}]
    }
  ],
  "moves_count": 2,
  "timed_out": false,
  "is_valid": true,
  "execution_time_ms": 3
}
The same board with only blue 2 in the rack has no move:

JSON
{
  "original_state": {"board": ["the run red 7-8-9"], "rack": ["blue 2"]},
  "moves": [],
  "moves_count": 0,
  "timed_out": false,
  "is_valid": true,
  "execution_time_ms": 1
}
If the limit had been reached before a move was found, the answer would be the same except for "timed_out": true.

How the move agent fits in:

The agent (project_rummikub_backend/agent) finds the moves. It has one function, get_move(hand, board, first_meld, board_sets), described in agent/greedy_advisor.md; how it works is explained in agent/greedy/HOW_IT_WORKS.md. It returns the moves together with a flag that says whether its time limit was reached; that flag is the response's timed_out. It enforces standard Rummikub rules (min 3 tiles per set, valid runs/groups, jokers), may rearrange the board, keeps its own 3-second limit, and checks every move it returns. On a first meld it only builds new sets from the rack worth at least 30 points.

The agent searches on the board as loose tiles. solver.py also gives it the sets on the table (board_sets), and the agent then lays out the board of every move so that it keeps as many of those sets unchanged as it can find. That does not change which moves are returned or their order; it only makes the steps shown to the player shorter. It keeps many sets, not always the largest possible number.

The agent knows nothing about the app. Its tiles are plain values with no ids, (number, "color") or "J". solver.py is the only code that calls it and converts between the two formats: Tile Objects become agent tiles (colors are matched by name), and each move of the agent becomes sets of the same physical tiles. A set that a move leaves unchanged keeps its id and its tile order; a changed set that still holds more than half of an original set's tiles keeps that set's id; any other set gets a new id. solver.py then checks every converted move (legal board, every tile id present exactly once, every board tile still on the board, a first meld leaves the sets on the table as they are) and does not return a move that fails.

main.py validates the request, calls solver.py, adds the solution_steps of each move (solution_steps.py compares the original board with the move's board by set id and tile id), passes timed_out on, and measures execution_time_ms.

Tests and timing. From project_rummikub_backend: "pytest" runs the backend's tests, and "python bench_solve_route.py" times POST /solve on varied states and checks every answer. From project_rummikub_backend/agent/greedy: "python -m unittest test_rummikub_greedy -v" runs the agent's own tests and "python bench_rummikub_greedy.py" its timing test.

5. Firestore Database Schema
Use these collections strictly:

users: uid (PK), display_name, total_tiles_dropped (the old leaderboard, no longer updated). Written only by the backend (added 2026-12-15, SCRUM-141): tiles_beating_algorithm (the leaderboard: tiles placed in Arena challenges the player won against the algorithm, best win per challenge), challenges_beaten, challenges_matched.

games_history: game_id (PK), user_id, timestamp, tiles_dropped, before_state (JSON), after_state (JSON), source ("solver" or "arena"). Optional fields, written only when they apply: challenge_id, algorithm_score, algorithm_after_state (JSON), first_meld (true), solution_steps (JSON), timed_out (true; added 2026-12-08, for a solve that stopped at its time limit; a record without it was not timed out). Used to view past solutions.

global_arena: challenge_id (PK), initial_state (JSON), algorithm_score (int). Used for community challenges.

vision_corrections: correction_id (PK), vision_output (JSON), user_corrected_output (JSON). Used for future model training.

6. App Flow & State Machine (Flutter)
Auth State: Managed by firebase_ui_auth.

Capture State: Camera capture -> Send to Roboflow -> Parse JSON.

Correction / Human-in-the-Loop State:

Render Game State in a GridView.

Interaction: Tap to select a tile -> Tap empty cell to move it. Tap tile -> Open dialog to change color/value.

Local Dart Validation: Run a local validation algorithm to visually highlight invalid sets (e.g., red border) before allowing submission.

Solving State: User taps "Solve" -> Call Solver API -> Display loading indicator.

Results State: A sidebar at the top left (a strip above the solution on a phone) lists every entry of moves in rank order, with its rank (id), tiles_used_from_rack and value_sum. Above the list is the status of the solve: a green dot and "Completed in <execution_time_ms>" when timed_out is false, a red dot and a warning that the result may be incomplete when it is true. The best move (id 1) is displayed first; choosing another entry displays that move in full (its board, remaining rack, the tiles that were moved from the rack highlighted, and its solution steps). With an empty moves: timed_out false tells the player there is no move and to draw a tile; timed_out true says that the search ran out of time, not that there is no move. Save the best move (id 1) to games_history, with timed_out when it is true; a timed-out move is not published to global_arena, and a time-out with no move saves nothing.

Community Challenge State: Fetch a puzzle from global_arena. User uses the same "Correction" UI to arrange tiles manually. Upon clicking "Submit", run local Dart validation and compare score against algorithm_score.

7. Developer Instructions for AI Output
When asked to generate Flutter code, provide complete, copy-pasteable widgets prioritizing functionality over complex styling.

The move search lives in project_rummikub_backend/agent and is used only through get_move. Ask before changing the agent's files. Its time limit is one constant, TIME_LIMIT_SECONDS = 3.0 in agent/greedy/rummikub_greedy.py; the backend adds no second limit around it. When asked to generate Python code for the backend, keep it plain, with clear names and comments.

Always implement local Dart logic to validate game sets to reduce unnecessary API calls to the solver.