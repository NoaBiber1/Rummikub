# Rummikub Move API

`api.py` is the single entry point to the Rummikub move policies. One call, `get_move`, gives the same position to every policy and returns their answers together in one dict.

```python
from api import get_move

moves = get_move(hand, board, first_meld=False)
```

| Key | Policy | Current value |
|---|---|---|
| `"greedy_result"` | Greedy solver: the moves that play the most hand tiles | A ranked list of up to 5 moves, or `"Draw a tile"` (see [Output](#output)) |
| `"max_q_result"` | Max-Q policy, reserved for the learned model | Always `''` until that model is integrated |

Each call is independent: nothing is remembered from one call to the next. A call returns within 3 seconds (see [Time limit](#time-limit)).

---

## Signature

```python
get_move(hand: list, board: list, first_meld: bool = False) -> dict
```

---

## Input

### Tile format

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

### `hand` — `list`

The player's tiles, in any order.

```python
hand = [(4, "red"), (9, "blue"), "J"]
```

### `board` — `list` (flat)

Every tile on the table as **one flat list**, with no set structure.

```python
board = [(3, "red"), (4, "red"), (5, "red"), (9, "blue"), (9, "black"), "J"]
```

Nested sets are **not** accepted:

```python
board = [[(3, "red"), (4, "red"), (5, "red")]]   # ValueError
```

The board must split **completely and disjointly** into legal sets, with every tile in exactly one set:

- **Group:** 3 or 4 tiles of the same number in different colours.
- **Run:** 3 to 13 consecutive numbers in one colour. 1 is always low; runs do not wrap past 13.
- **Joker:** may stand in for any tile.

This is checked before anything else, whatever the hand holds. For example, `[(5, "red"), (6, "red")]` raises even if the hand holds the red 7.

**Copy limit:** across `hand` and `board` together, no tile may appear more than twice, and there are at most two jokers.

### `first_meld` — `bool`, default `False`

| Value | Turn type | Rule |
|---|---|---|
| `False` | Ordinary turn | The whole board may be rearranged, as long as every board tile ends up in a legal set. |
| `True` | Initial meld | The move must be **new sets from the hand alone**, worth **at least 30 points**, with the board left untouched. A joker counts as the number it represents. |

---

## Output

`get_move` returns a dict with exactly two keys:

```python
{"greedy_result": <moves>, "max_q_result": ''}
```

`<moves>` is one of two things.

### 1. Tiles can be played: a list of moves

```python
[move, move, ...]        # 1 to 5 moves, best first
```

Position in the list is rank: index `0` is the best move, index `1` the next best, and so on.

**What counts as a move.** A move is the set of tiles taken from the hand, jokers included. Playing 5-6-7 and playing 5-6-7 plus a joker are two different moves. How the table is arranged afterwards does not make a different move: for each move, one legal arrangement is returned, and no two moves in the list take the same tiles from the hand.

**Ranking.** Moves are ranked by the number of tiles played (more is better), then by the sum of the values of those tiles (higher is better). A tile's value is its number; a joker's value is 30. The list holds the true best moves: if the position has more than 5 moves the best 5 are returned, otherwise all of them.

**Ties.** Moves equal on both counts are listed in the order the solver finds them. The same input always gives the same output, unless a call is cut off by the [time limit](#time-limit).

Each move is a 5-tuple:

```python
(hand, action, sBoard, numOfTails, valueSum)
```

| Position | Name | Type | Meaning |
|---|---|---|---|
| 0 | `hand` | `list` of tiles | Tiles left in the hand, in their original order |
| 1 | `action` | `list` of tiles | Tiles moved from the hand to the table, in hand order |
| 2 | `sBoard` | `list` of `list`s of tiles | Every set on the table after the move (see below) |
| 3 | `numOfTails` | `int` | Number of tiles played; always `len(action)` |
| 4 | `valueSum` | `int` | Sum of the values of the tiles in `action`; a joker counts 30 |

About `sBoard`:

- Each inner list is one legal group or run, in display order. Runs are ascending, and a joker sits in the position whose number it takes.
- Together the sets hold each original board tile and each played tile **exactly once**.
- On an initial-meld turn, the board's own sets come first and the new sets follow.

The tuple is a named tuple, so its parts are also available as `.hand`, `.action`, `.sBoard`, `.numOfTails` and `.valueSum`.

Every move has been checked against the rules before it is returned (`policies/greedy/rummikub_check.py`): each set is a legal group or run, and the tiles on the new board are exactly the old board's tiles plus the tiles in `action`.

### 2. No tile can be played: a string

```python
"Draw a tile"
```

This is the exact string. It stands in place of the list; an empty list is never returned.

### Time limit

A call returns within **3 seconds**. The greedy solver finds the moves one after another, best first, and gives each search only the time that is left.

If the time runs out, the moves already found are returned. They are still correct and in rank order, but the list may be shorter than it would have been. If the time runs out before the best move is proven, the best move found so far is returned as the only entry; if there is none, the answer is `"Draw a tile"`.

On the test positions (2,716 states from all stages of play, including the hardest ones with both jokers in play) the limit was never reached; see `policies/greedy/HOW_IT_WORKS.md` for the timings.

### JSON structure

The result is returned as a Python `dict`. Serialised with `json.dumps(result)`, it has the following JSON structure.

**When tiles can be played:**

For `hand = [(4, "red"), (9, "blue"), (1, "black")]` and a board holding the three nines other than blue and the red run 5-6-7, there are three moves:

```json
{
  "greedy_result": [
    [
      [[1, "black"]],
      [[4, "red"], [9, "blue"]],
      [
        [[9, "red"], [9, "yellow"], [9, "blue"], [9, "black"]],
        [[4, "red"], [5, "red"], [6, "red"], [7, "red"]]
      ],
      2,
      13
    ],
    [
      [[4, "red"], [1, "black"]],
      [[9, "blue"]],
      [
        [[9, "red"], [9, "yellow"], [9, "blue"], [9, "black"]],
        [[5, "red"], [6, "red"], [7, "red"]]
      ],
      1,
      9
    ],
    [
      [[9, "blue"], [1, "black"]],
      [[4, "red"]],
      [
        [[9, "red"], [9, "yellow"], [9, "black"]],
        [[4, "red"], [5, "red"], [6, "red"], [7, "red"]]
      ],
      1,
      4
    ]
  ],
  "max_q_result": ""
}
```

Here `"greedy_result"` is an array of 1 to 5 moves, best first. Each move is an array of exactly five elements, in this order:

| Index | Field | JSON type | Content |
|---|---|---|---|
| `0` | `hand` | array of tiles | Tiles left in the hand |
| `1` | `action` | array of tiles | Tiles played from the hand |
| `2` | `sBoard` | array of arrays of tiles | Every set on the table after the move |
| `3` | `numOfTails` | integer | Number of tiles played |
| `4` | `valueSum` | integer | Sum of the values of the tiles played (joker = 30) |

**When no tile can be played:**

```json
{
  "greedy_result": "Draw a tile",
  "max_q_result": ""
}
```

**Tiles in JSON:**

| Tile | Python | JSON |
|---|---|---|
| Number tile | `(5, "red")` | `[5, "red"]` |
| Joker | `"J"` | `"J"` |

**Overall shape:**

```text
{
  "greedy_result": [move, ...]  |  "Draw a tile",
  "max_q_result":  ""
}

move          : [hand, action, sBoard, numOfTails, valueSum]
hand, action  : [tile, ...]
sBoard        : [[tile, tile, tile, ...], ...]
numOfTails    : integer
valueSum      : integer
tile          : [number, "color"]  |  "J"
number        : 1..13
color         : "red" | "yellow" | "blue" | "black"
```

JSON has no tuples or named tuples. Each move tuple and each tile tuple therefore become arrays, and the field names `hand`, `action`, `sBoard`, `numOfTails` and `valueSum` exist only as positions `0`–`4`. To pass a JSON tile back into `get_move`, convert it to a tuple again: `[5, "red"]` → `(5, "red")`.

### Per key

| Key | Value |
|---|---|
| `"greedy_result"` | A list of up to 5 moves, best first, or `"Draw a tile"`. Index `0` is the play placing the most hand tiles; ties are broken toward the higher value sum (number value; joker = 30). |
| `"max_q_result"` | Currently always `''`. |

---

## Errors

| Exception | Raised when |
|---|---|
| `TypeError` | `hand` or `board` is not a `list` |
| `ValueError` | A tile is not in the [tile format](#tile-format); a tile or the joker appears more than twice across hand and board; or the board cannot be split into legal sets |
| `RuntimeError` | The HiGHS solver behind the greedy policy fails |

---

## Examples

**Ordinary turn: extending a run**

```python
>>> moves = get_move([(4, "red"), (9, "blue")], [(5, "red"), (6, "red"), (7, "red")])
>>> len(moves["greedy_result"])
1
>>> hand, action, sBoard, numOfTails, valueSum = moves["greedy_result"][0]
>>> hand
[(9, 'blue')]
>>> action
[(4, 'red')]
>>> sBoard
[[(4, 'red'), (5, 'red'), (6, 'red'), (7, 'red')]]
>>> numOfTails
1
>>> valueSum
4
>>> moves["max_q_result"]
''
```

**Several moves, ranked**

```python
>>> result = get_move([(5, "red"), (6, "red"), (7, "red"), (8, "red")], [])["greedy_result"]
>>> [(move.numOfTails, move.valueSum, move.action) for move in result]
[(4, 26, [(5, 'red'), (6, 'red'), (7, 'red'), (8, 'red')]),
 (3, 21, [(6, 'red'), (7, 'red'), (8, 'red')]),
 (3, 18, [(5, 'red'), (6, 'red'), (7, 'red')])]
```

The position has exactly three moves, so three are returned.

**Initial meld: a board tile cannot help**

```python
>>> get_move([(13, "red")], [(10, "red"), (11, "red"), (12, "red")], first_meld=True)
{'greedy_result': 'Draw a tile', 'max_q_result': ''}
```

**Illegal board**

```python
>>> get_move([(7, "red")], [(5, "red"), (6, "red")])
Traceback (most recent call last):
  ...
ValueError: board tiles cannot be partitioned into valid sets
```

---

## Setup

- **Requirements:** Python 3 and `highspy` (the HiGHS solver). PuLP is no longer needed.

  ```bash
  pip install highspy
  ```

- **Tests and timing** (run from `policies/greedy`):

  ```bash
  python -m unittest test_rummikub_greedy -v     # all tests
  python bench_rummikub_greedy.py                # time every test position as a first call
  ```
