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
      +GameState optimalState
      +int tilesUsedFromRack
      +bool isValid
      +int executionTimeMs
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
      +solveBoard(GameState) SolveResult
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
      +saveSolverSolution()
      +saveArenaAttempt()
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
    class OptimalState {
      <<Pydantic>>
      +list~Set~ board
      +int tiles_used_from_rack
      +list~Tile~ remaining_rack
      +list~SolutionStep~ solution_steps
    }
    class SolveResponse {
      <<Pydantic>>
      +GameState original_state
      +OptimalState optimal_state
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
      +solve() POST /solve
      +vision_workflow() POST /vision/workflow
      +vision_group() POST /vision/group
      +game_turn() POST /game/turn
      +game_end() POST /game/end
      +challenge_list() GET /challenge/list
      +challenge_submit() POST /challenge/id/submit
      +leaderboard() GET /leaderboard
    }
    class Validator {
      <<validator.py>>
      +validate_board(board) tuple
      +validate_tile_ids(GameState) tuple
      +classify_tiles(tiles) SetType
    }
    class Solver {
      <<solver.py>>
      +solve_rummikub(GameState) OptimalState
      -_deck_templates()
      -_build_result()
      -_self_check()
    }
    class MeldGenerator {
      <<meld_generator.py>>
      +generate_candidates(GameState, max_candidates) list~Candidate~
      +generate_candidate_sets(GameState) list~Set~
    }
    class Candidate {
      +SetType kind
      +tuple tiles
      +str? original_set_id
      +id_key frozenset
      +to_set() Set
    }
    class SolutionSteps {
      <<solution_steps.py>>
      +compute_solution_steps(initial_board, initial_rack, final_board) list~SolutionStep~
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
      +recognize(image_bytes) dict
      +detect_tiles(img) list
      +classify_crops(crops) list
    }
    class DB {
      <<db.py SQLite>>
      game_sessions
      turn_history
      community_challenges
      challenge_submissions
    }

    Set "1" *-- "*" Tile
    Tile --> TileColor
    Set --> SetType
    GameState *-- Set
    GameState *-- Tile
    SolveResponse *-- GameState
    SolveResponse *-- OptimalState
    OptimalState *-- SolutionStep
    SolutionStep --> StepType
    FastAPIApp --> Validator
    FastAPIApp --> Solver
    FastAPIApp --> SolutionSteps
    FastAPIApp --> VisionGrouping
    FastAPIApp --> LocalPipeline
    FastAPIApp --> DB
    Solver --> MeldGenerator
    MeldGenerator ..> Candidate : creates
    VisionGrouping ..> Detection : creates
    VisionGrouping --> Validator
    Solver ..> OptimalState : returns
```
