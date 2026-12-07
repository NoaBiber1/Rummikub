# System Architecture & Development Guidelines: Rummikub Smart Assistant

## Context for AI Agent
You are an Expert Full-Stack Developer and Algorithm Engineer assisting a team of 3 Computer Science students in building their final capstone project. 
The deadline is extremely tight (~1 month). You must prioritize speed of delivery, clean architecture, Separation of Concerns, robust type-checking, and avoiding over-engineering. Do NOT suggest complex DevOps pipelines or intricate UI animations for the MVP.

## 1. Project Overview & Constraints
*   **Goal:** Build a mobile app that takes pictures of a Rummikub board and rack, recognizes the tiles, allows manual user correction, and calculates the optimal move to drop the maximum number of tiles from the rack to the board.
*   **Time Limit:** A solve MUST return within 3 seconds. The limit is enforced inside the move agent (`project_rummikub_backend/agent`), which gives its solver only the time that is left and returns the moves found so far when the time runs out.
*   **UI Simplicity:** Do NOT implement complex Drag & Drop mechanics. Use a simple "Tap to Select -> Tap to Move" mechanism for grid interactions.

## 2. Tech Stack (Strictly Adhere)
*   **Frontend (Mobile):** Flutter (Dart) for iOS & Android. Use simple state management (Provider or Riverpod).
*   **Authentication:** Firebase Auth (Use `firebase_ui_auth` for zero-boilerplate UI).
*   **Backend & DB:** Firebase Firestore (NoSQL).
*   **Computer Vision:** YOLOv8 accessed directly via Roboflow Hosted Inference API (called from Flutter). Do NOT build a custom Python server for vision.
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
A. Vision API (Roboflow Inference)
Caller: Flutter Frontend.

Input: Base64 Image or direct file upload to Roboflow URL.

Output: Bounding boxes and class labels (Color_Number).

Frontend Logic: Flutter maps the bounding boxes to the Game State Object based on spatial coordinates (y-axis for rows, x-axis for ordering).

B. Solver API (Python Endpoint: POST /solve)
Input: Game State Object JSON. One optional extra field, "first_meld" (boolean, default false): true while the player has not yet made the initial meld.

Input that cannot be solved is refused before the search, with a readable message in "detail":

422: the JSON is not a Game State Object (unknown color, value outside 0-13, missing field).

400: a set on the board is not a legal run or group (the message names the set), a tile id appears more than once, or the state holds more than two copies of a tile or more than two jokers.

Output: the best moves, best first, at most 5.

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
  "is_valid": true,
  "execution_time_ms": 12
}
Ranking: more tiles_used_from_rack first; between moves with the same count, the higher value_sum first. A move is the set of tiles taken from the rack, so no two moves play the same tiles. Every move has its own board, its own remaining_rack and its own solution_steps.

When no tile can be played, "moves" is an empty array and "moves_count" is 0. The app then shows original_state.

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
  "is_valid": true,
  "execution_time_ms": 12
}
The same board with only blue 2 in the rack has no move:

JSON
{
  "original_state": {"board": ["the run red 7-8-9"], "rack": ["blue 2"]},
  "moves": [],
  "moves_count": 0,
  "is_valid": true,
  "execution_time_ms": 2
}
How the move agent fits in:

The agent (project_rummikub_backend/agent) finds the moves. It has one function, get_move(hand, board, first_meld), described in agent/greedy_advisor.md; how it works is explained in agent/greedy/HOW_IT_WORKS.md. It enforces standard Rummikub rules (min 3 tiles per set, valid runs/groups, jokers), rearranges the board freely, keeps its own 3-second limit, and checks every move it returns. On a first meld it only builds new sets from the rack worth at least 30 points.

The agent knows nothing about the app. Its tiles are plain values with no ids, (number, "color") or "J", and its board is a flat list of tiles with no sets. solver.py is the only code that calls it and converts between the two formats: Tile Objects become agent tiles (colors are matched by name), and each move of the agent becomes sets of the same physical tiles. A set that a move leaves unchanged keeps its id and its tile order; a set that was only made longer or shorter keeps its id; any other set gets a new id. solver.py then checks every converted move (legal board, every tile id present exactly once, every board tile still on the board, a first meld leaves the sets on the table as they are) and does not return a move that fails.

main.py validates the request, calls solver.py, adds the solution_steps of each move (solution_steps.py compares the original board with the move's board by set id and tile id), and measures execution_time_ms.

5. Firestore Database Schema
Use these collections strictly:

users: uid (PK), display_name, total_tiles_dropped.

games_history: game_id (PK), user_id, timestamp, tiles_dropped, before_state (JSON), after_state (JSON). Used to view past solutions.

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

Result State: Display the best move (the entry of moves with id 1) and let the user look at the other moves by id. Highlight tiles that were moved from the rack. Save to games_history.

Community Challenge State: Fetch a puzzle from global_arena. User uses the same "Correction" UI to arrange tiles manually. Upon clicking "Submit", run local Dart validation and compare score against algorithm_score.

7. Developer Instructions for AI Output
When asked to generate Flutter code, provide complete, copy-pasteable widgets prioritizing functionality over complex styling.

The move search lives in project_rummikub_backend/agent and is used only through get_move. Backend work does not change the agent's files. Its time limit is one constant, TIME_LIMIT_SECONDS = 3.0 in agent/greedy/rummikub_greedy.py; the backend adds no second limit around it. When asked to generate Python code for the backend, keep it plain, with clear names and comments.

Always implement local Dart logic to validate game sets to reduce unnecessary API calls to the solver.