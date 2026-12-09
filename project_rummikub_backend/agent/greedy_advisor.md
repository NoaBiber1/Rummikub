# Greedy Rummikub advisor

`greedy_advisor.py` is the single entry point to the greedy Rummikub agent. External code imports only from it. It has one function:

```python
from greedy_advisor import get_move

result, timed_out = get_move(hand, board, first_meld=False, board_sets=None)
```

Given a hand and the tiles on the table, `get_move` returns the moves that put the most hand tiles on the table: a ranked list of up to 5 moves, or `"Draw a tile"` when nothing can be played. With it comes a flag that says whether the time limit cut the search short.

Each call is independent: nothing is remembered from one call to the next, and every call uses a solver of its own, so calls may run at the same time. A call returns within 3 seconds (see [Time limit](#time-limit)).

A detailed explanation of the method, with a worked example, the performance review and the test evidence, is in [greedy/HOW_IT_WORKS.md](greedy/HOW_IT_WORKS.md).

---

## Input

```python
get_move(hand: list, board: list, first_meld: bool = False, board_sets: list | None = None)
```

### Tiles

Every tile, in both `hand` and `board`, is **exactly** one of:

| Tile | Format | Example |
|---|---|---|
| Joker | the string `"J"` | `"J"` |
| Number tile | a 2-tuple `(number, color)`, in that order | `(5, "red")` |

- `number` is an `int` from `1` to `13`.
- `color` is one of `"red"`, `"yellow"`, `"blue"`, `"black"` (lower case).

Anything else raises `ValueError`:

| Rejected | Why |
|---|---|
| `("red", 5)` | wrong order |
| `[5, "red"]` | list, not tuple |
| `"5 red"`, `"red5"` | string, not tuple |
| `(5, "Red")`, `(5, "green")` | colour not one of the four lower-case names |
| `(14, "red")`, `(0, "red")` | number out of range |
| `(5.0, "red")`, `(True, "red")` | number not an `int` |
| `"j"`, `"joker"` | joker must be exactly `"J"` |

### `hand`

A `list` of the player's tiles, in any order.

```python
hand = [(4, "red"), (9, "blue"), "J"]
```

### `board`

A `list` of every tile on the table, **flat**, with no set structure.

```python
board = [(3, "red"), (4, "red"), (5, "red"), (9, "blue"), (9, "black"), "J"]
```

Nested sets such as `[[(3, "red"), (4, "red"), (5, "red")]]` raise `ValueError`.

The board must split completely into legal sets, with every tile in exactly one set:

- **Group:** 3 or 4 tiles of the same number in different colours.
- **Run:** 3 to 13 consecutive numbers in one colour. 1 is always low; runs do not wrap past 13.
- **Joker:** may stand in for any tile.

This is checked before anything else, whatever the hand holds. For example, `[(5, "red"), (6, "red")]` raises `ValueError` even if the hand holds the red 7.

**Copy limit:** across `hand` and `board` together, no tile may appear more than twice, and there are at most two jokers.

### `board_sets` (optional)

The sets as they lie on the table: a `list` of sets, each a `list` of tiles in the order they lie.

```python
board      = [(3, "red"), (4, "red"), (5, "red"), (9, "blue"), (9, "black"), "J"]
board_sets = [[(3, "red"), (4, "red"), (5, "red")], [(9, "blue"), (9, "black"), "J"]]
```

- Together the sets must hold exactly the tiles of `board`. Otherwise `ValueError` is raised.
- `board` is still required, and it is still what the search works on.
- **What it changes.** Only the boards. The agent looks for moves on the loose tiles, so the board it would return for a move is one legal arrangement with no regard for the sets that lay on the table. Given `board_sets`, the board of every move shows as many of those sets unchanged as the agent can find (see [How it works, in short](#how-it-works-in-short)).
- **What it does not change.** The moves, their number, their order, `numOfTails` and `valueSum` are the same with and without `board_sets`.
- A set that is not a legal group or run in the order given (for example a run listed out of order) cannot be kept. It is not an error, as long as the board as a whole is legal.
- Without `board_sets` (`None`) the boards are as the search leaves them.

### `first_meld`

| Value | Turn type | Rule |
|---|---|---|
| `False` (default) | Ordinary turn | The whole board may be rearranged, as long as every board tile ends up in a legal set. |
| `True` | Initial meld | The move must be new sets from the hand alone, worth at least 30 points, with the board left untouched. A joker counts as the number it represents. |

---

## Output

`get_move` returns a pair:

```python
(result, timed_out)
```

| Part | Type | Meaning |
|---|---|---|
| `result` | `list` of moves, or the string `"Draw a tile"` | The moves, best first; described below |
| `timed_out` | `bool` | `True` if the call stopped because of the time limit, so `result` is only what was found in time |

When `timed_out` is `False`, `result` is the complete answer. When it is `True`, there may be more moves or better moves than the ones in `result`, and `"Draw a tile"` does not mean that no tile can be played (see [Time limit](#time-limit)).

`result` is one of two things.

### 1. Tiles can be played: a list of moves

```python
[move, move, ...]        # 1 to 5 moves, best first
```

Position in the list is rank: index `0` is the best move.

- **What counts as a move.** A move is the set of tiles taken from the hand, jokers included. Playing 5-6-7 and playing 5-6-7 plus a joker are two different moves. How the table is arranged afterwards does not make a different move: one legal arrangement is returned with each move, and no two moves in the list take the same tiles from the hand.
- **Ranking.** By the number of tiles played (more is better), then by the sum of their values (higher is better). A tile's value is its number; a joker's value is 30.
- **How many.** These are the true best moves. If the position has more than 5 moves the best 5 are returned, otherwise all of them.
- **Ties.** Moves equal on both counts are listed in the order the solver finds them. The same input always gives the same output, unless the call is cut off by the time limit.

Each move is a 5-tuple:

```python
(hand, action, sBoard, numOfTails, valueSum)
```

| Position | Name | Type | Meaning |
|---|---|---|---|
| 0 | `hand` | `list` of tiles | Tiles left in the hand, in their original order |
| 1 | `action` | `list` of tiles | Tiles moved from the hand to the table, in hand order |
| 2 | `sBoard` | `list` of `list`s of tiles | Every set on the table after the move |
| 3 | `numOfTails` | `int` | Number of tiles played; always `len(action)` |
| 4 | `valueSum` | `int` | Sum of the values of the tiles in `action`; a joker counts 30 |

About `sBoard`:

- Each inner list is one legal group or run, in display order. Runs are ascending, and a joker sits in the position whose number it takes.
- Together the sets hold each original board tile and each played tile exactly once.
- With `board_sets`, the sets of the table that are left unchanged come first, in table order, each exactly as it was given (same tiles in the same order). The other sets follow.
- On an initial-meld turn, the board's own sets come first and the new sets follow. With `board_sets`, the board's own sets are exactly the sets given, when all of them are legal.

The tuple is a named tuple, so its parts are also available as `.hand`, `.action`, `.sBoard`, `.numOfTails` and `.valueSum`.

### 2. No tile can be played: a string

```python
"Draw a tile"
```

This is the exact string. It stands in place of the list; an empty list is never returned. With `timed_out` equal to `False` it means that no tile can be played. With `timed_out` equal to `True` it means that no move was found before the time ran out.

### As JSON

`json.dumps(get_move(...))` turns every tuple into an array, so the field names exist only as positions:

```text
answer        : [result, timed_out]
result        : [move, ...]  |  "Draw a tile"
timed_out     : true  |  false
move          : [hand, action, sBoard, numOfTails, valueSum]
hand, action  : [tile, ...]
sBoard        : [[tile, tile, tile, ...], ...]
tile          : [number, "color"]  |  "J"
```

To pass a JSON tile back into `get_move`, convert it to a tuple again: `[5, "red"]` → `(5, "red")`.

### Errors

| Exception | Raised when |
|---|---|
| `TypeError` | `hand`, `board`, `board_sets` or one of the sets in it is not a list |
| `ValueError` | A tile is not in the tile format; a tile or the joker appears more than twice across hand and board; the board cannot be split into legal sets; or `board_sets` does not hold exactly the tiles of `board` |
| `RuntimeError` | The HiGHS solver fails |

### Time limit

A call returns within **3 seconds**. The moves are found one after another, best first.

| If the time runs out | `result` | `timed_out` |
|---|---|---|
| after one or more moves were found | those moves; they are correct and in rank order, the list is only shorter | `True` |
| before the best move was proven | the best move found so far, as the only entry; or `"Draw a tile"` if there is none | `True` |
| while the board is still being checked | `"Draw a tile"` | `True` |
| never: the search finished | the complete answer | `False` |

`timed_out` is about the moves only. Rearranging the boards for `board_sets` also counts toward the 3 seconds: if the time is up before a board has been rearranged, the move is returned with the board the search left, and `timed_out` stays `False`, because the list of moves is complete.

On the 2,716 test positions the limit was never reached in any run of 2026-12-07 and 2026-12-08; the slowest call in those runs took about 0.85 s (847.5 ms, on the laptop).

---

## Examples

**Ordinary turn: extending a run**

```python
>>> result, timed_out = get_move([(4, "red"), (9, "blue")], [(5, "red"), (6, "red"), (7, "red")])
>>> timed_out
False
>>> len(result)
1
>>> hand, action, sBoard, numOfTails, valueSum = result[0]
>>> hand
[(9, 'blue')]
>>> action
[(4, 'red')]
>>> sBoard
[[(4, 'red'), (5, 'red'), (6, 'red'), (7, 'red')]]
>>> numOfTails, valueSum
(1, 4)
```

**Several moves, ranked**

```python
>>> result, timed_out = get_move([(5, "red"), (6, "red"), (7, "red"), (8, "red")], [])
>>> [(move.numOfTails, move.valueSum, move.action) for move in result]
[(4, 26, [(5, 'red'), (6, 'red'), (7, 'red'), (8, 'red')]),
 (3, 21, [(6, 'red'), (7, 'red'), (8, 'red')]),
 (3, 18, [(5, 'red'), (6, 'red'), (7, 'red')])]
```

The position has exactly three moves, so three are returned.

**Initial meld: a board tile cannot help**

```python
>>> get_move([(13, "red")], [(10, "red"), (11, "red"), (12, "red")], first_meld=True)
('Draw a tile', False)
```

`False`: the search finished, so there really is no move.

**The sets on the table are kept**

Three runs on the table, and a hand that could also join them as three groups of four:

```python
>>> board_sets = [[(1, "red"), (2, "red"), (3, "red")],
...               [(1, "blue"), (2, "blue"), (3, "blue")],
...               [(1, "black"), (2, "black"), (3, "black")]]
>>> board = [tile for tile_set in board_sets for tile in tile_set]
>>> hand = [(1, "yellow"), (2, "yellow"), (3, "yellow")]
>>> result, timed_out = get_move(hand, board)
>>> result[0].sBoard
[[(1, 'red'), (1, 'yellow'), (1, 'blue'), (1, 'black')],
 [(2, 'red'), (2, 'yellow'), (2, 'blue'), (2, 'black')],
 [(3, 'red'), (3, 'yellow'), (3, 'blue'), (3, 'black')]]
>>> result, timed_out = get_move(hand, board, False, board_sets)
>>> result[0].sBoard
[[(1, 'red'), (2, 'red'), (3, 'red')],
 [(1, 'blue'), (2, 'blue'), (3, 'blue')],
 [(1, 'black'), (2, 'black'), (3, 'black')],
 [(1, 'yellow'), (2, 'yellow'), (3, 'yellow')]]
```

Both answers play the same three tiles. Only the board differs.

**Illegal board**

```python
>>> get_move([(7, "red")], [(5, "red"), (6, "red")])
Traceback (most recent call last):
  ...
ValueError: board tiles cannot be partitioned into valid sets
```

---

## How it works, in short

The position is written as an integer program and solved with the HiGHS solver.

- **The model.** The unknowns say how many copies of each possible set lie on the table, how many jokers stand in for each tile type, and, for each hand tile, whether it is played (a 0/1 "switch"). One equation per tile type makes the table hold exactly the board's tiles plus the hand tiles played. The score counts the tiles played first and their value sum second.
- **The board check.** The model is first solved with no hand tile allowed. If that fails, the board is illegal and `ValueError` is raised.
- **The five best moves.** The solver returns the best move. One more row then rules out exactly that set of hand tiles, and the model is solved again, up to five times. Each solve gives the best move not yet ruled out, so the list is in rank order.
- **The sets on the table.** When `board_sets` is given, each move's board is rearranged after the moves are found, without the solver (`greedy/rummikub_put_back.py`). The table's sets that are on the board already are kept. Each other set of the table is taken out of the board; if the tiles left over in the sets it was taken from can be laid out as legal sets by a short trial-and-error search, the set is kept, otherwise the board stays as it was. This keeps many sets but not always the largest possible number. On an initial meld the table's sets are returned as they were given.
- **The check.** Every move is tested against the rules by separate code (`greedy/rummikub_check.py`) before it is returned, with its final board.
- **The time limit.** Each solve is given only the time that is left of the 3 seconds. `timed_out` reports whether a solve was stopped by it.

The full explanation is in [greedy/HOW_IT_WORKS.md](greedy/HOW_IT_WORKS.md).

---

## Setup, tests and timing

**Requirements:** Python 3 and `highspy` (the HiGHS solver). No other package is needed. The backend pins `highspy==1.15.1`, the version all measurements were made with.

```bash
pip install highspy==1.15.1
```

**Using it from other code.** Put the `agent` folder on Python's path, or run from inside it, and import `get_move` from `greedy_advisor`. The module adds the `greedy` folder to the path by itself.

**Tests and timing test.** Both run from inside the `greedy` folder:

```bash
cd greedy
python -m unittest test_rummikub_greedy -v     # all 71 tests, about 9 minutes
python bench_rummikub_greedy.py                # timing test: every test position as a first call, about 2 minutes
python bench_rummikub_greedy.py --with-sets    # the same, with the sets on the table given as well, about 4 minutes
```

The timing test prints the machine, the time distribution by jokers in play, stage of play and source, and how often the time limit was reached. It exits with status 1 if any answer fails a check or any call takes longer than 3 seconds.

The test positions are stored with loose boards. With `--with-sets` every board first gets a set structure (the arrangement the agent's own model finds for the board alone), and the report also says how many of those sets move 1 leaves unchanged, with and without `board_sets`.

**Files**

| File | What it is |
|---|---|
| `greedy_advisor.py` | The entry point: `get_move` |
| `greedy/rummikub_greedy.py` | The agent: model, five-move loop, time limit, time-out flag |
| `greedy/rummikub_melds.py`, `greedy/rummikub_tiles.py` | The sets and tiles the model is built from |
| `greedy/rummikub_put_back.py` | Puts the table's sets back into each move's board (`board_sets`) |
| `greedy/rummikub_check.py` | The rules check run on every move |
| `greedy/test_rummikub_greedy.py` | The tests |
| `greedy/bench_rummikub_greedy.py` | The timing test |
| `greedy/fixtures/ilp_reference.json` | The 2,716 test positions with their reference answers |
| `greedy/dp_reference_for_tests.py` | A second method used only by the tests as a cross-check |
| `greedy/build_ilp_fixture.py` | Record of how the test positions were built |
| `greedy/HOW_IT_WORKS.md` | The detailed explanation |
