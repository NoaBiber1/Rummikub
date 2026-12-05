from enum import Enum
from typing import Optional

from pydantic import BaseModel, Field


class TileColor(str, Enum):
    RED = "RED"
    BLUE = "BLUE"
    BLACK = "BLACK"
    YELLOW = "YELLOW"
    JOKER = "JOKER"


class SetType(str, Enum):
    RUN = "RUN"
    GROUP = "GROUP"
    INVALID = "INVALID"


class Tile(BaseModel):
    id: str = Field(..., description="UUID")
    color: TileColor
    value: int = Field(..., ge=0, le=13, description="1-13, or 0 for JOKER")


class Set(BaseModel):
    id: str = Field(..., description="UUID")
    type: SetType
    tiles: list[Tile]


class GameState(BaseModel):
    board: list[Set]
    rack: list[Tile]


class StepType(str, Enum):
    PLACE_FROM_RACK = "PLACE_FROM_RACK"
    MOVE_BETWEEN_SETS = "MOVE_BETWEEN_SETS"
    FORM_NEW_SET = "FORM_NEW_SET"
    DISBAND_SET = "DISBAND_SET"


class SolutionStep(BaseModel):
    stepIndex: int = Field(..., ge=0, description="0-based position in the sequence")
    type: StepType
    sourceSetId: Optional[str] = Field(None, description="Set the tiles come from; None for the rack or a new set")
    targetSetId: Optional[str] = Field(None, description="Set the tiles go to; None for a disband")
    tiles: list[Tile]
    description: str


class SolveRequest(GameState):
    """A game state plus how to solve it. ``first_meld`` is an additive field:
    the player has not opened yet (the 30-point rule applies)."""

    first_meld: bool = False
    # Additive: with a Firebase ID token, also save the game to history,
    # publish it as an Arena challenge and credit the leaderboard. Previews,
    # re-solves and tests leave it false and write nothing.
    record: bool = False


# Frozen contract with the Flutter client. Do not rename these fields.
# Demo: python backend on :8000; Flutter uses 127.0.0.1 (or 10.0.2.2 on Android emulator).
# ``solution_steps`` is an additive field (defaults to empty) for the step-by-step viewer.
class OptimalState(BaseModel):
    board: list[Set]
    tiles_used_from_rack: int
    remaining_rack: list[Tile]
    solution_steps: list[SolutionStep] = Field(default_factory=list)


class SolveRecord(BaseModel):
    """What ``/solve`` with ``record: true`` stored."""

    history_id: str
    challenge_id: Optional[str] = Field(None, description="None when nothing was placed (not published)")
    points_added: int
    total_tiles_dropped: int


class SolveResponse(BaseModel):
    original_state: GameState
    optimal_state: OptimalState
    is_valid: bool
    execution_time_ms: int
    # Additive: only filled when the request asked to record.
    record: Optional[SolveRecord] = None


class ArenaSubmitRequest(BaseModel):
    challenge_id: str = Field(..., min_length=1, max_length=1500)
    board: list[Set]


class ArenaSubmitResponse(BaseModel):
    attempt_id: str
    challenge_id: str
    tiles_placed: int
    algorithm_score: int
    score: int = Field(..., description="tiles_placed - algorithm_score")
    beat_algorithm: bool
    previous_best: int
    points_added: int
    total_tiles_dropped: int
    # The player solved this position with Solve, so it counts nothing.
    practice: bool = False
