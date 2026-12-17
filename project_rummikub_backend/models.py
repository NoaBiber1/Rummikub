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


# The /solve response: the contract with the Flutter client. The app reads
# these field names, so a rename here must be made in the app as well.
# Demo: python backend on :8000; Flutter uses 127.0.0.1 (or 10.0.2.2 on Android emulator).
class Move(BaseModel):
    """One move the player can make: the table and the rack after it."""

    id: int = Field(..., ge=1, description="The move's rank: 1 is the best move")
    tiles_used_from_rack: int = Field(..., description="How many rack tiles the move plays")
    value_sum: int = Field(
        ..., description="Sum of the values of the rack tiles played; a joker counts 30"
    )
    board: list[Set] = Field(..., description="Every set on the table after the move")
    remaining_rack: list[Tile] = Field(..., description="The rack tiles the move does not play")
    solution_steps: list[SolutionStep] = Field(
        default_factory=list, description="How to get from the original board to this one"
    )


class SolveRecord(BaseModel):
    """What ``/solve`` with ``record: true`` stored."""

    history_id: str
    challenge_id: Optional[str] = Field(None, description="None when nothing was placed (not published)")


class SolveResponse(BaseModel):
    original_state: GameState
    # Best move first, at most 5. Ranked by tiles played, then by their value
    # sum. Empty when no tile can be played, or when time ran out before a
    # move was found (``timed_out`` tells the two apart).
    moves: list[Move]
    moves_count: int = Field(..., description="Number of moves in ``moves`` (0 to 5)")
    timed_out: bool = Field(
        ...,
        description=(
            "True when the search stopped at its time limit: the result is partial, "
            "so there may be more moves or better moves than the ones returned"
        ),
    )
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
    previous_best: int = Field(..., description="Most tiles placed in an earlier win on this challenge (0 without one)")
    points_added: int = Field(..., description="Added to the leaderboard: only a win, and only beyond the earlier best win")
    tiles_beating_algorithm: int = Field(..., description="The player's leaderboard total after this attempt")
    # The player solved this position with Solve, so it counts nothing.
    practice: bool = False
