# Class UML – Rummikub Assistant (draft)

## 1. Client (Flutter)

```mermaid
classDiagram
    direction LR
    class Tile {
      +String id
      +String color
      +int value
      +int? rackRow
      +fromJson(json) Tile
      +toJson() Map
      +copyWith() Tile
    }
    class TileSet {
      +String id
      +String type
      +List~Tile~ tiles
      +bool isValid
      +fromJson(json) TileSet
    }
    class GameState {
      +List~TileSet~ board
      +List~Tile~ rack
      +int rackSize
      +bool isAllSetsValid
      +addTileToRack(Tile) GameState
      +removeTileFromRack(id) GameState
      +addSetToBoard(TileSet) GameState
      +updateSetOnBoard(id, TileSet) GameState
    }
    class SolveResult {
      +GameState originalState
      +List~SolveMove~ moves
      +bool timedOut
      +bool isValid
      +int executionTimeMs
      +SolveMove bestMove
    }
    class SolveMove {
      +int id
      +GameState state
      +int tilesUsedFromRack
      +int valueSum
      +List~SolutionStep~ solutionSteps
    }
    class SolutionStep {
      +int stepIndex
      +SolutionStepType type
      +String? sourceSetId
      +String? targetSetId
      +List~Tile~ tiles
      +String description
    }
    class SolutionStepType {
      <<enumeration>>
      DISBAND_SET
      PLACE_FROM_RACK
      MOVE_BETWEEN_SETS
      FORM_NEW_SET
    }
    class ArenaChallenge {
      +String id
      +String title
      +GameState initialState
      +int algorithmScore
      +GameState? algorithmAfterState
      +String source
    }
    class SetValidator {
      <<utility>>
      +validateBoard(board) (bool, String)$
      +isBoardValid(board)$ bool
      +classifySet(TileSet)$ TileSet
      +classifyGameState(GameState)$ GameState
      +isJoker(Tile)$ bool
    }
    class GameStateFingerprint {
      <<utility>>
      +canonical(GameState)$ String
      +challengeId(GameState)$ String
    }
    class GameProvider {
      <<ChangeNotifier>>
      -GameState _gameState
      -GameState _visionOutput
      -String _sessionId
      +updateGameState(GameState, fromVision)
      +updateBoard(board)
      +updateRack(rack)
      +recordTurn(userId, state) GameTurn
      +mergeWithNextSet(setId)
      +splitSet(setId, index)
      +moveTile(...)
      +beginArena(GameState)
      +endGame()
    }
    class ApiService {
      +solveBoard(GameState, firstMeld, record) SolveResult
      +submitArenaAttempt(challengeId, board) ArenaAttemptResult
      +recordTurn(userId, state, sessionId, moveApplied) GameTurn
      +endGame(sessionId)
      +listChallenges() List~CommunityChallenge~
      +submitChallenge(challengeId, userId, board) ChallengeResult
      +getLeaderboard() List~RankedPlayer~
    }
    class VisionService {
      +processBoardAndRack(boardImage, rackImage) GameState
      +detectTiles(image) List~TileDetection~
      +runWorkflow(bytes)
    }
    class VisionParser {
      <<utility>>
      +parseLabel(raw)$
      +detectionsFromResponse(json)$ List~TileDetection~
      +gameStateFromPhotos(board, rack)$ GameState
    }
    class TileDetection {
      +double x, y, width, height
      +double confidence
      +String color
      +int value
      +toTile(rackRow) Tile
    }
    class FirebaseService {
      +ensureCurrentUser()
      +saveVisionCorrection()
      +getLeaderboard()
      +getRecentGames()
      +getArenaChallenges()
    }

    TileSet "1" *-- "*" Tile
    GameState "1" *-- "*" TileSet : board
    GameState "1" *-- "*" Tile : rack
    SolveResult --> GameState
    SolveResult "1" *-- "*" SolutionStep
    SolutionStep --> SolutionStepType
    ArenaChallenge --> GameState
    GameProvider --> GameState
    GameProvider --> ApiService
    ApiService ..> SolveResult : returns
    VisionService --> VisionParser
    VisionParser ..> TileDetection : creates
    TileDetection ..> Tile : toTile
    VisionService ..> GameState : builds
    SetValidator ..> GameState
    GameStateFingerprint ..> GameState
    FirebaseService ..> ArenaChallenge
```

## 2. Backend (Python / FastAPI)

Brought up to date with the code on 2026-12-08. The picture `class-uml-backend.png` was rendered from the earlier diagram and has not been rendered again.

`GreedyAdvisor`, `GreedySolver`, `MoveResult`, `PutBack`, `RulesCheck` and `Templates` are the move agent, in `project_rummikub_backend/agent` (`greedy_advisor.py`) and `agent/greedy` (the others). `solve_rummikub` returns the pair (list of `Move`, timed_out); `get_move` returns the pair (list of `MoveResult` or the string "Draw a tile", timed_out).

```mermaid
classDiagram
    direction LR
    class TileColor {
      <<enumeration>>
      RED
      BLUE
      BLACK
      YELLOW
      JOKER
    }
    class SetType {
      <<enumeration>>
      RUN
      GROUP
      INVALID
    }
    class Tile {
      <<Pydantic>>
      +str id
      +TileColor color
      +int value
    }
    class Set {
      <<Pydantic>>
      +str id
      +SetType type
      +list~Tile~ tiles
    }
    class GameState {
      <<Pydantic>>
      +list~Set~ board
      +list~Tile~ rack
    }
    class SolveRequest {
      <<Pydantic>>
      +bool first_meld
    }
    class Move {
      <<Pydantic>>
      +int id
      +int tiles_used_from_rack
      +int value_sum
      +list~Set~ board
      +list~Tile~ remaining_rack
      +list~SolutionStep~ solution_steps
    }
    class SolveResponse {
      <<Pydantic>>
      +GameState original_state
      +list~Move~ moves
      +int moves_count
      +bool timed_out
      +bool is_valid
      +int execution_time_ms
    }
    class StepType {
      <<enumeration>>
      PLACE_FROM_RACK
      MOVE_BETWEEN_SETS
      FORM_NEW_SET
      DISBAND_SET
    }
    class SolutionStep {
      <<Pydantic>>
      +int stepIndex
      +StepType type
      +str? sourceSetId
      +str? targetSetId
      +list~Tile~ tiles
      +str description
    }
    class FastAPIApp {
      <<main.py>>
      +health() GET /health
      +solve() POST /solve
      +vision_workflow() POST /vision/workflow
      +vision_group() POST /vision/group
    }
    class Validator {
      <<validator.py>>
      +validate_board(board) tuple
      +validate_tile_ids(GameState) tuple
      +validate_tile_counts(GameState) tuple
      +classify_tiles(tiles) SetType
      +meld_points(tiles) int
      +validate_opening(initial, final) tuple
    }
    class Solver {
      <<solver.py>>
      +solve_rummikub(GameState, first_meld) tuple
      -_agent_tile(Tile)
      -_convert_move()
      -_build_board()
      -_choose_set_ids()
      -_find_problem()
    }
    class GreedyAdvisor {
      <<greedy_advisor.py>>
      +get_move(hand, board, first_meld, board_sets) tuple
    }
    class GreedySolver {
      <<rummikub_greedy.py>>
      +bool timed_out
      +solve(hand, board, first_meld, board_sets) list~MoveResult~
    }
    class MoveResult {
      <<named tuple>>
      +list hand
      +list action
      +list sBoard
      +int numOfTails
      +int valueSum
    }
    class PutBack {
      <<rummikub_put_back.py>>
      +put_back_board_sets(layouts, board_sets, deadline) list
      +lay_out(counts) list
    }
    class RulesCheck {
      <<rummikub_check.py>>
      +find_move_problem(hand, board, move, first_meld) str?
    }
    class Templates {
      <<rummikub_melds.py>>
      +catalogue() tuple
      +templates_by_tile() tuple
      +assemble(placed) list
    }
    class SolutionSteps {
      <<solution_steps.py>>
      +compute_solution_steps(initial_board, initial_rack, final_board) list~SolutionStep~
    }
    class ChallengeScoring {
      <<challenge_scoring.py>>
      +count_placed_rack_tiles(initial, final_board, first_meld) int
      +challenge_score(human_placed, ai_placed) int
      +position_fingerprint(GameState) str
      +rescore_challenge(data) dict
    }
    class VisionGrouping {
      <<vision_grouping.py>>
      +parse_detections(payload) list~Detection~
      +group_vision_detections(payload, options) dict
    }
    class Detection {
      +str detection_id
      +str label
      +float confidence
      +float? x, y, width, height
      +TileIdentity? tile
      +bool has_geometry
    }
    class LocalPipeline {
      <<local_pipeline.py>>
      +warm_up()
      +recognize(image_bytes) dict
      +detect_boxes(img) array
      +detect_tiles(img) list
      +classify_crops(crops) list
    }

    Set "1" *-- "*" Tile
    Tile --> TileColor
    Set --> SetType
    GameState *-- Set
    GameState *-- Tile
    SolveRequest --|> GameState
    SolveResponse *-- GameState
    SolveResponse *-- Move
    Move *-- Set
    Move *-- Tile
    Move *-- SolutionStep
    SolutionStep --> StepType
    FastAPIApp --> Validator
    FastAPIApp --> Solver
    FastAPIApp --> SolutionSteps
    FastAPIApp --> VisionGrouping
    FastAPIApp --> LocalPipeline
    FastAPIApp ..> SolveResponse : returns
    Solver --> GreedyAdvisor : get_move
    Solver --> Validator
    Solver ..> Move : creates
    GreedyAdvisor --> GreedySolver : one per call
    GreedySolver --> Templates
    GreedySolver --> PutBack
    GreedySolver --> RulesCheck
    GreedySolver ..> MoveResult : returns
    PutBack --> Templates
    ChallengeScoring --> Solver
    ChallengeScoring --> Validator
    VisionGrouping ..> Detection : creates
    VisionGrouping --> Validator
```
