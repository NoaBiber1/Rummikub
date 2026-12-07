# Greedy Rummikub advisor

`greedy_advisor.py` is the single entry point to the greedy Rummikub agent. External code imports only from it. It has one function:

```python
from greedy_advisor import get_move

result = get_move(hand, board, first_meld=False)
```

Given a hand and the tiles on the table, `get_move` returns the moves that put the most hand tiles on the table: a ranked list of up to 5 moves, or `"Draw a tile"` when nothing can be played.

Each call is independent: nothing is remembered from one call to the next. A call returns within 3 seconds (see [Time limit](#time-limit)).

A detailed explanation of the method, with a worked example, the performance review and the test evidence, is in [greedy/HOW_IT_WORKS.md](greedy/HOW_IT_WORKS.md).

---

## Input

```python
get_move(hand: list, board: list, first_meld: bool = False)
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

### `first_meld`

| Value | Turn type | Rule |
|---|---|---|
| `False` (default) | Ordinary turn | The whole board may be rearranged, as long as every board tile ends up in a legal set. |
| `True` | Initial meld | The move must be new sets from the hand alone, worth at least 30 points, with the board left untouched. A joker counts as the number it represents. |

---

## Output

`get_move` returns one of two things.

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
- On an initial-meld turn, the board's own sets come first and the new sets follow.

The tuple is a named tuple, so its parts are also available as `.hand`, `.action`, `.sBoard`, `.numOfTails` and `.valueSum`.

### 2. No tile can be played: a string

```python
"Draw a tile"
```

This is the exact string. It stands in place of the list; an empty list is never returned.

### As JSON

`json.dumps(get_move(...))` turns every tuple into an array, so the field names exist only as positions `0` to `4`:

```text
result        : [move, ...]  |  "Draw a tile"
move          : [hand, action, sBoard, numOfTails, valueSum]
hand, action  : [tile, ...]
sBoard        : [[tile, tile, tile, ...], ...]
tile          : [number, "color"]  |  "J"
```

To pass a JSON tile back into `get_move`, convert it to a tuple again: `[5, "red"]` → `(5, "red")`.

### Errors

| Exception | Raised when |
|---|---|
| `TypeError` | `hand` or `board` is not a list |
| `ValueError` | A tile is not in the tile format; a tile or the joker appears more than twice across hand and board; or the board cannot be split into legal sets |
| `RuntimeError` | The HiGHS solver fails |

### Time limit

A call returns within **3 seconds**. The moves are found one after another, best first.

| If the time runs out | What is returned |
|---|---|
| after one or more moves were found | those moves; they are correct and in rank order, the list is only shorter |
| before the best move was proven | the best move found so far, as the only entry; or `"Draw a tile"` if there is none |
| while the board is still being checked | `"Draw a tile"` |

On the 2,716 test positions the limit was never reached; the slowest call took about 1.1 s.

---

## Examples

**Ordinary turn: extending a run**

```python
>>> result = get_move([(4, "red"), (9, "blue")], [(5, "red"), (6, "red"), (7, "red")])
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
>>> result = get_move([(5, "red"), (6, "red"), (7, "red"), (8, "red")], [])
>>> [(move.numOfTails, move.valueSum, move.action) for move in result]
[(4, 26, [(5, 'red'), (6, 'red'), (7, 'red'), (8, 'red')]),
 (3, 21, [(6, 'red'), (7, 'red'), (8, 'red')]),
 (3, 18, [(5, 'red'), (6, 'red'), (7, 'red')])]
```

The position has exactly three moves, so three are returned.

**Initial meld: a board tile cannot help**

```python
>>> get_move([(13, "red")], [(10, "red"), (11, "red"), (12, "red")], first_meld=True)
'Draw a tile'
```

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
- **The check.** Every move is tested against the rules by separate code (`greedy/rummikub_check.py`) before it is returned.
- **The time limit.** Each solve is given only the time that is left of the 3 seconds.

The full explanation is in [greedy/HOW_IT_WORKS.md](greedy/HOW_IT_WORKS.md).

---

## Setup, tests and timing

**Requirements:** Python 3 and `highspy` (the HiGHS solver). No other package is needed.

```bash
pip install highspy
```

**Using it from other code.** Put the `agent` folder on Python's path, or run from inside it, and import `get_move` from `greedy_advisor`. The module adds the `greedy` folder to the path by itself.

**Tests and timing test.** Both run from inside the `greedy` folder:

```bash
cd greedy
python -m unittest test_rummikub_greedy -v     # all tests, about 8 minutes
python bench_rummikub_greedy.py                # timing test: every test position as a first call, about 2 minutes
```

The timing test prints the machine, the time distribution by jokers in play, stage of play and source, and how often the time limit was reached. It exits with status 1 if any answer fails a check or any call takes longer than 3 seconds.

**Files**

| File | What it is |
|---|---|
| `greedy_advisor.py` | The entry point: `get_move` |
| `greedy/rummikub_greedy.py` | The agent: model, five-move loop, time limit |
| `greedy/rummikub_melds.py`, `greedy/rummikub_tiles.py` | The sets and tiles the model is built from |
| `greedy/rummikub_check.py` | The rules check run on every move |
| `greedy/test_rummikub_greedy.py` | The tests |
| `greedy/bench_rummikub_greedy.py` | The timing test |
| `greedy/fixtures/ilp_reference.json` | The 2,716 test positions with their reference answers |
| `greedy/dp_reference_for_tests.py` | A second method used only by the tests as a cross-check |
| `greedy/build_ilp_fixture.py` | Record of how the test positions were built |
| `greedy/HOW_IT_WORKS.md` | The detailed explanation |
