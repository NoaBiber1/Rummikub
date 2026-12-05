# How the greedy agent works

The agent answers one question: given my hand and the tiles on the table, which moves put the most tiles on the table? It returns up to five moves, best first, or `"Draw a tile"`.

- A **move** is the set of tiles taken from the hand, jokers included. The arrangement of the table afterwards is not part of the move; one legal arrangement comes with each move.
- Moves are **ranked** by the number of tiles played, then by the sum of their values (a joker counts 30).
- Each call stands alone. Nothing is remembered from one call to the next.

The code is in `rummikub_greedy.py`. It describes the position as an integer program and lets the HiGHS solver find the best solution.

## 1. The model

An integer program has unknowns that must be whole numbers, linear equations they must satisfy, and a linear score to maximise.

**Templates.** `rummikub_melds.py` lists every set that can exist without jokers: all groups of 3 and 4, and all runs of length 3, 4 and 5 (185 templates). Longer runs are not listed because any longer run can be cut into pieces of 3 to 5; the pieces are joined again when the answer is displayed.

**Unknowns.**

| Unknown | Meaning | Range |
|---|---|---|
| one per template | how many copies of that set lie on the table | 0, 1 or 2 |
| one per tile type (only if a joker is in play) | how many jokers stand in for a tile of that type | 0 to the number of jokers |
| one **switch** per hand tile | 1 if the tile is played, 0 if it is kept | 0 or 1 |

Only templates that the tiles in play can fill are used, counting jokers for the missing tiles.

**Equations.** For every tile type:

```
copies of the type in the chosen templates
    − jokers standing in for the type
    − switches of that type that are on
    = tiles of that type on the board
```

In words: the real tiles of this type that the table needs are supplied by the hand tiles played and by exactly the board's tiles. So every board tile stays on the table, and nothing appears there that came from nowhere. One more equation of the same shape counts the jokers.

**Score.** Each switch that is on earns `1000 + the tile's value`. All tiles together are worth 788 points, less than 1000, so one extra tile always beats any difference in value. The best solution therefore plays the most tiles and, among those, the highest value sum.

### Worked example

Hand: red 4, blue 9, red 8. Board: red 5, red 6, red 7.

Six templates can be filled from these tiles: the red runs 4-5-6, 5-6-7, 6-7-8, 4-5-6-7, 5-6-7-8 and 4-5-6-7-8. Call their unknowns `a` to `f` in that order. Blue 9 fits no template, so it gets no switch and can never be played. Red 4 and red 8 get the switches `s4` and `s8`.

```
red 4:  a         + d     + f − s4 = 0
red 5:  a + b     + d + e + f      = 1
red 6:  a + b + c + d + e + f      = 1
red 7:      b + c + d + e + f      = 1
red 8:          c     + e + f − s8 = 0

maximise 1004·s4 + 1008·s8
```

The best solution is `f = 1, s4 = 1, s8 = 1`: the run 4-5-6-7-8, playing two tiles worth 12.

## 2. Is the board legal?

One more row counts the hand tiles played: `s4 + s8` in the example. Before looking for moves, the agent fixes this count at 0 and solves once. This asks: "can the board be arranged with nothing added?". In the example the answer is yes (`b = 1`). If there is no solution, the board cannot be split into legal sets and the agent raises `ValueError`, whatever the hand holds.

The count is then required to be at least 1, and the search for moves starts.

## 3. The five best moves

The solver gives one best move. To get the next one, the agent adds a row that rules out exactly that move, and solves again. It repeats this up to five times and stops early when the solver reports that nothing is left.

The row says: **at least one switch must differ from the move just found.** Counting the differences:

```
(sum of the switches that were off) + (sum of 1 − switch, for those that were on) ≥ 1
```

In the example:

| Solve | Rows added so far | Best solution | Move |
|---|---|---|---|
| 1 | — | `s4 = 1, s8 = 1` | red 4 and red 8 (2 tiles, 12) |
| 2 | `(1 − s4) + (1 − s8) ≥ 1` | `s8 = 1` | red 8 (1 tile, 8) |
| 3 | `s4 + (1 − s8) ≥ 1` | `s4 = 1` | red 4 (1 tile, 4) |
| 4 | `(1 − s4) + s8 ≥ 1` | none left | stop |

The answer has three moves. Each solve returns the best move not yet ruled out, so the moves come out in rank order by construction.

**Why this rules out exactly one move.**

- *Different arrangements of the table.* The row mentions only switches. Two solutions that arrange the table differently but play the same hand tiles have the same switches, so both are ruled out together and the move cannot appear twice.
- *Jokers.* A hand joker has a switch like any other tile. "5-6-7" and "5-6-7 plus the joker" differ in that switch, so they are two moves. Where the joker sits on the table is decided by the other unknowns, not by a switch, so it never makes two moves out of one.
- *Two equal tiles in the hand.* Two red 4s would give two ways to say "one red 4 is played" (first on, or second on). To prevent that, the second switch may be on only if the first is. Then "none", "one" and "both" each have exactly one switch pattern, and ruling out a pattern rules out one move and nothing else.

**Equal scores.** Moves with the same number of tiles and the same value sum are listed in the order the solver finds them. The solver is deterministic, so the same input always gives the same output. This was tested by solving states twice, and by solving all 2,716 test positions under time limits of 1.5, 3 and 30 seconds: every answer was identical. The one exception is a call that is cut off by the time limit: a solver stopped at its deadline may pick another of several equally good moves. The scores it returns are still the true best ones.

## 4. Initial meld

Before a player's first meld, the rules allow only new sets made from the hand, worth at least 30 points, and the board may not be touched. A joker counts as the tile it stands for.

The agent builds two models. The first holds only the board; solving it checks that the board is legal and gives its sets. The second holds only the hand, with one more row: the points of the chosen templates must be at least 30. The moves come from the second model with the same solve-and-rule-out loop. The answer lists the board's sets first and the new sets after them.

## 5. Every move is checked before it is returned

`rummikub_check.py` knows nothing about the model or the solver. For each move it checks, from the rules alone, that every set on the new board is a legal group or run, that the new board holds exactly the old board's tiles plus the tiles played, and that the tiles left plus the tiles played are the original hand. For an initial meld it also checks that the new sets are worth 30 points.

A move that fails is not returned and is written to the log as a bug. This has not happened on any test position.

## 6. Time limit

`TIME_LIMIT_SECONDS = 3.0` is the limit for a whole call. It is defined once. `RESERVED_SECONDS = 0.25` of it is kept for the work after the solver's last look at the clock (laying out and checking the moves).

Each solve is told how much time is left and stops there at the latest.

| When the time runs out | What is returned |
|---|---|
| after one or more moves were found | those moves; they are correct and in rank order, the list is only shorter |
| before the first move was proven best | the best move the solver holds at that moment, alone; or `"Draw a tile"` if it holds none |
| during the board check | `"Draw a tile"` |

`GreedySolver.timed_out` says whether this happened. On the 2,716 test positions it never did, in any run; the slowest call in the slowest run took 1.13 s.

## 7. Performance: what was measured and what was changed

All timings are first calls on this laptop (Windows 11, Intel i7-1255U, Python 3.14, highspy 1.15.1), in random order, with nothing kept between states.

**Where the original agent spent a first call** (one move, mean 32 ms):

| Part | Share |
|---|---|
| HiGHS solving, two solves per call | 88% |
| of which the separate solve that checks the board | 47% of the call |
| PuLP: building the model objects, copying them into HiGHS, reading the answer back | 10% |
| choosing the usable templates | 0.2% |

So almost all the time was inside the solver, and half of it went to checking the board.

**Changes kept.** Measured on 400 random test positions, each solved by every variant back to back so that changes in the laptop's speed cancel out. The starting point is the five-move loop built the way the original agent worked: 98.4 ms per call.

| Change | Measured gain | Effect on the code |
|---|---|---|
| Switch off HiGHS's "feasibility jump" start heuristic | 98.4 → 41.2 ms (−58%) | one settings line |
| Keep one model in HiGHS for all solves of a call, and do the board check in that same model | 41.2 → 38.7 ms (−6%; median −20%) | simpler: rows are just added, and the board check is "tiles played = 0" |
| Switch off symmetry detection | −1% mean, −11% median | one settings line |
| Hand all variables to HiGHS in one call instead of one call each | 47.8 → 37.6 ms (−21%) | a small list class, `_Variables` |
| Talk to HiGHS directly instead of through PuLP | needed for the kept model; PuLP's own work was about 10% of the original call | one small class, `_Model`; PuLP is no longer needed |
| Remove the caches for board checks | no effect on a first call | less code |

Keeping the model across solves gave no gain in the mean on its own (−0.4%, median −15%). It is kept because the code is simpler with it and it lets the board check share the model.

**Changes tried and not kept.**

| Change | Measured | Why not |
|---|---|---|
| Hand the rows over in one call as well | no measurable gain (rows cost 0.4 ms per call) | needs a compressed row format that is harder to read |
| After each move, cap the score of later moves | −7% mean, but a worse maximum | no clear gain |
| HiGHS presolve on | +25% slower | stays off, as in the original |
| One solver thread | between −2% and −18% in separate runs | HiGHS shares its threads across the whole process; if other code in the same process uses HiGHS with a different setting, solves fail. Not applied; can be turned on with one line if the agent is the only HiGHS user. |

**Before and after, all 2,716 test positions** (each solved by all four variants back to back, on the laptop's performance cores):

| | mean | median | 95% | 99% | max |
|---|---|---|---|---|---|
| Original agent, one move | 43.1 ms | 37.7 | 87.2 | 162.6 | 702.1 |
| Five moves, built the way the original worked | 106.8 ms | 85.9 | 277.8 | 408.2 | 759.9 |
| Final agent, stopped after one move | 12.5 ms | 7.3 | 37.9 | 114.8 | 283.9 |
| **Final agent, five moves** | **42.5 ms** | **18.0** | **154.7** | **279.4** | **529.4** |

Five moves now take the time one move took before. In the final agent 95% of a call is inside HiGHS (about four solves per call); building the model, laying out the sets and the rules check are together under 5%.

**Plain runs of the timing test** (`python bench_rummikub_greedy.py`, all 2,716 positions, five moves, no cores chosen). The laptop's speed changes from run to run with its power state and with the cores Windows gives the program, so the same test was run several times:

| Run | mean | median | 95% | 99% | max | fallback fired |
|---|---|---|---|---|---|---|
| Fastest (inside the test suite) | 27.3 ms | 10.9 | 102.8 | 179.0 | 330.5 | 0 |
| Restricted to the slower efficiency cores | 39.4 ms | 16.0 | 147.6 | 263.7 | 471.8 | 0 |
| Slowest (laptop in a slow period) | 71.0 ms | 26.9 | 269.3 | 505.1 | 1131.8 | 0 |

By jokers in play, in the fastest and the slowest run: no joker 7 / 19 ms mean (max 150 / 389), one joker 22 / 58 ms (max 251 / 729), both jokers 54 / 137 ms (max 331 / 1132). Initial-meld turns: 13 / 33 ms mean (max 206 / 569). The slowest calls are always late-game tables with both jokers in play.

## 8. How it was verified

Run from this folder:

```
python -m unittest test_rummikub_greedy -v      all tests (about 8 minutes)
python bench_rummikub_greedy.py                 the timing test alone (about 2 minutes)
```

| Evidence | Where |
|---|---|
| Index 0 has the same number of tiles and value sum as the original agent on all 2,716 fixture states | `Fixture`, and the timing script |
| Every returned move is legal by `rummikub_check` | every test that solves a position |
| Lists are in rank order, hold no repeated move, and have at most 5 entries | the same |
| On small hands the list equals the true best five, found by judging every selection of hand tiles with an exhaustive search; hands and boards include jokers | `BruteForceTopFive` |
| The five best scores agree with a dynamic program that works in a completely different way | `DynamicProgramCrossCheck` (`dp_reference_for_tests.py`, never used by the agent) |
| The same input gives the same output | `Determinism` |
| An illegal board raises `ValueError`, whatever the hand | `BoardValidation` |
| The limit is respected and a cut-short answer is a correct beginning of the full one | `TimeLimit` |
| `"Draw a tile"` when no move exists | `RuleScenarios` |

`fixtures/ilp_reference.json` holds the test positions: games of 2 to 4 players sampled equally from four stages of play (before the initial meld, early, middle, late), random positions, a stress set (both jokers in play, crowded tables, hands of up to 45 tiles) and small rule cases. `build_ilp_fixture.py` records how it was made.
