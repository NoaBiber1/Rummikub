# How the greedy agent works: the detailed explanation

This is the detailed companion to [../greedy_advisor.md](../greedy_advisor.md). That document has the interface: the input and output formats, what counts as a move, how moves are ranked, what is returned when the time runs out, and the commands for the tests. This one explains the method behind it, with a worked example, and records what was measured.

The code is in `rummikub_greedy.py`. It describes the position as an integer program and lets the HiGHS solver find the best solution. One step works without the solver: when the caller also says which sets lie on the table, each move's board is rearranged afterwards to keep those sets (`rummikub_put_back.py`, section 5).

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

**Equal scores.** Among moves with equal scores the solver decides which comes first. It is deterministic, so the order is fixed for a given input. Only a solve that is stopped at its deadline may pick another of several equally good moves; the scores it returns are still the true best ones.

## 4. Initial meld

Before a player's first meld, the rules allow only new sets made from the hand, worth at least 30 points, and the board may not be touched. A joker counts as the tile it stands for.

The agent builds two models. The first holds only the board; solving it checks that the board is legal and gives its sets. The second holds only the hand, with one more row: the points of the chosen templates must be at least 30. The moves come from the second model with the same solve-and-rule-out loop. The answer lists the board's sets first and the new sets after them.

When the caller gives the sets on the table (`board_sets`) and every one of them is a legal set, the first model is not needed: legal sets that hold exactly the board's tiles prove that the board is legal, and the answer lists those sets exactly as they were given. The moves come from the second model either way, so they are the same with and without `board_sets`.

## 5. The sets on the table

**The problem.** The model works on loose tiles. For the best move it returns one legal arrangement of the table, and it has no reason to prefer the sets that were lying there. Three runs on the table can come back as three groups, although the move did not need to touch them. A player who follows the advice then breaks up and rebuilds sets for nothing.

**Why not ask the solver.** The moves and their order must not depend on this, so the solves that find the moves are left exactly as they are, and the board is chosen afterwards. Choosing it with the solver means one more solve for every move, and such a solve costs about as much as finding the move. That was measured on a trial version (500 test positions, one paired run, 2026-12-07): an extra solve for every move made a call 92% slower, an extra solve for move 1 only 19% slower. A plain-Python step is used instead.

**The method** (`put_back_board_sets` in `rummikub_put_back.py`), for the board of one move:

1. Start from the solver's board. Its sets are *free*: they may still be taken apart. The table's sets that are on this board already are kept at once and are no longer free.
2. Take the other sets of the table one at a time, in table order. Take the set's tiles out of the free sets that hold them. A tile is taken from a set that is broken already if one of those has it, so that as few sets as possible are broken.
3. The broken sets are left with some tiles. Try to lay out these leftover tiles as legal sets (`lay_out`, below). If that works, the table's set is kept, and the new sets replace the broken ones among the free sets. If it does not work, nothing changes and the next set is tried.

The result lists the kept sets first, in table order and exactly as they were given, and the free sets after them.

**Worked example.** Table: the runs red 1-2-3, blue 1-2-3 and black 1-2-3. Hand: yellow 1, 2, 3. The move plays all three. The solver's board is three groups: the four 1s, the four 2s and the four 3s.

| Set of the table | Tiles taken out | Leftovers | Laid out as | Kept? |
|---|---|---|---|---|
| red 1-2-3 | red 1, 2, 3, one from each group | yellow, blue, black 1; the same of 2 and of 3 | three groups of three | yes |
| blue 1-2-3 | blue 1, 2, 3, one from each group of three | yellow 1, black 1, yellow 2, black 2, yellow 3, black 3 | the runs yellow 1-2-3 and black 1-2-3 | yes |
| black 1-2-3 | black 1, 2, 3: the whole run that the step before laid out | none | nothing to lay out | yes |

The board is now the three original runs and a new run yellow 1-2-3. The move is the same; the player only adds a run.

**Laying out the leftovers** (`lay_out`). The lowest tile of the pile must lie in some set. Every template that contains it is tried in turn (the same 185 templates the model uses), a joker taking the place of each tile the template needs and the pile lacks. For each try the rest of the pile is laid out the same way. Two things keep this short: the search stops after `SEARCH_STEP_LIMIT = 200` steps, and it never uses a joker in place of a tile that is in the pile. So a failed search means "no layout found", not "no layout exists". The limit is a number of steps, not a time, so the same tiles always give the same result.

**What it guarantees, and what it does not.**

- Every step turns a legal board into a legal board with the same tiles. Each move is still checked with its final board before it is returned (section 6).
- A board never shows fewer of the table's sets than the solver's own board did, because the sets already there are kept before anything is taken apart.
- It does not always find the largest possible number of kept sets. A set is kept only when the tiles left around it can be repaired on their own. The measured shares are in section 8.
- A set of the table that is not legal as it lies (a run given out of order, for example) is never kept.
- The step counts toward the time limit. If the limit is reached, the move is returned with the solver's board (section 7).

## 6. Every move is checked before it is returned

`rummikub_check.py` knows nothing about the model or the solver. For each move it checks, from the rules alone, that every set on the new board is a legal group or run, that the new board holds exactly the old board's tiles plus the tiles played, and that the tiles left plus the tiles played are the original hand. For an initial meld it also checks that the new sets are worth 30 points.

A move that fails is not returned and is written to the log as a bug. This has not happened on any test position.

## 7. Time limit

`TIME_LIMIT_SECONDS = 3.0` is the limit for a whole call. It is defined once. `RESERVED_SECONDS = 0.25` of it is kept for the work after the solver's last look at the clock (laying out and checking the moves).

Before every solve the agent works out how much time is left and passes that to HiGHS as the solve's own limit, so the board check and all the move solves together stay inside the limit. HiGHS stops on time to within about a millisecond.

A solve can end in four ways: a proven best solution, a proof that no solution exists, time out while holding a solution that is not yet proven best, or time out with nothing. Only a proven best solution is added to the list as the next move. The one exception is the first move: if time runs out before it is proven, the unproven solution is still a legal move and is returned alone. What the caller receives in each case is listed under "Time limit" in `greedy_advisor.md`.

`GreedySolver.timed_out` says whether a call ran out of time, and `get_move` returns it next to the answer: `(result, timed_out)`. The flag belongs to the solver object, so `get_move` creates a solver for every call; one solver shared by two calls running at the same time could report the other call's flag. Creating a solver costs about 0.2 microseconds (section 8).

The flag is about the moves. Putting the table's sets back (section 5) also counts toward the limit: before each set of the table it looks at the clock, and once the deadline has passed it returns the solver's board unchanged. It never sets `timed_out`, because the list of moves is complete by then.

On the 2,716 test positions no call ran out of time in any run of 2026-12-07 and 2026-12-08; the slowest call in those runs took about 0.85 s (847.5 ms, on the laptop).

## 8. Performance: what was measured and what was changed

All timings are first calls on this laptop (Windows 11, Intel i7-1255U, Python 3.14, highspy 1.15.1), in random order, with nothing kept between states.

The section has two parts. "The time-out flag and the sets on the table" was measured on 2026-12-08 with the current code. Everything from "Where the original agent spent a first call" onwards is the earlier history of the solver's speed: it was measured on 2026-12-05 and **was not measured again on 2026-12-08**. The variants it compares (the PuLP version, for example) are no longer in the code.

### The time-out flag and the sets on the table (measured 2026-12-08)

**How it was measured.** Three versions of the agent were loaded in one process: the agent as it was before these two changes (*before*), the agent with the time-out flag, where `get_move` creates a solver for every call (*flag*), and the current agent, which is also given the sets on the table and puts them back (*flag + sets*). Every one of the 2,716 test positions was solved by all three, back to back, through `get_move`; which of the three went first rotated from position to position. The whole run was repeated three times. The laptop's speed drifts by more than 10% from run to run, so only a paired comparison like this one can show a difference of a few percent.

The fixture stores every board as loose tiles. For this run each board was given a set structure: the arrangement the agent's own model finds for the board alone.

Milliseconds per `get_move` call, all 2,716 positions:

| Repeat | Version | mean | median | 95% | max | mean against the row above |
|---|---|---|---|---|---|---|
| 1 | before | 44.28 | 17.74 | 165.6 | 813.2 | |
| 1 | flag | 44.19 | 17.42 | 162.9 | 711.7 | −0.2% |
| 1 | flag + sets | 44.34 | 16.23 | 170.7 | 847.5 | +0.3% |
| 2 | before | 45.06 | 18.18 | 170.6 | 633.6 | |
| 2 | flag | 44.95 | 18.51 | 171.6 | 616.5 | −0.3% |
| 2 | flag + sets | 44.88 | 17.27 | 171.1 | 687.0 | −0.1% |
| 3 | before | 39.30 | 16.20 | 143.7 | 616.1 | |
| 3 | flag | 39.36 | 16.75 | 143.7 | 571.2 | +0.1% |
| 3 | flag + sets | 39.50 | 14.77 | 149.1 | 726.6 | +0.3% |

Against *before*, the current agent's mean is +0.1%, −0.4% and +0.5% in the three repeats. In all three repeats every answer of *flag* and of *flag + sets* was identical to the answer of *before* in the tiles played, the tiles left, the counts, the value sums and the order of the moves; every move of the current agent passed the rules check; no call ran out of time and none took longer than 3 seconds.

**What each change costs.**

- *The flag.* The only added work is creating a `GreedySolver` for every call. Timed on its own (20,000 creations), that takes about 0.2 microseconds. The −0.2%, −0.3% and +0.1% above are the noise of the measurement.
- *The sets.* The flat total hides two effects that pull in opposite directions:

| Kind of turn | Positions | Repeat 1 | Repeat 2 | Repeat 3 |
|---|---|---|---|---|
| Ordinary turns: mean ms, *flag* → *flag + sets* | 2,121 | 50.85 → 52.44 (+3.1%) | 51.62 → 53.17 (+3.0%) | 45.33 → 46.93 (+3.5%) |
| Initial melds: mean ms, *flag* → *flag + sets* | 595 | 20.47 → 15.46 (−24.5%) | 21.15 → 15.34 (−27.5%) | 18.09 → 13.01 (−28.0%) |

  On an ordinary turn the put-back step is extra work. On an initial meld the table's sets are returned as given and the board's own solve is skipped (section 4), which saves more than the step costs anywhere.
- *The put-back step alone*, timed inside one more pass over the fixture: 6,164 boards in 1,557 calls. Per board: mean 0.43 ms, median 0.13 ms, 95% 1.80 ms, longest 20.30 ms. Averaged over all 2,716 calls it is 0.98 ms per call.

**What it buys.** The table's sets that move 1 leaves unchanged (ordinary turns that have a move):

| Boards | Sets | Without `board_sets` | With `board_sets` |
|---|---|---|---|
| The fixture, with the set structure described above | 17,493 | 7,064 (40.4%) | 8,995 (51.4%) |
| 1,500 random boards with a real set structure, from the generator of the backend's tests (1,394 have a move) | 12,249 | 3,372 (27.5%) | 4,967 (40.6%) |

Counted over all the moves of an answer, not only move 1, the share goes from 34.7% to 47.3% on the fixture and from 27.0% to 40.0% on the random boards. On the random boards, too, no answer differed in its moves or their order.

**Variants that were tried and not kept** (2026-12-07, trial code, 500 test positions, one paired run each; share of unchanged sets in move 1 on those 500 positions, where the agent without `board_sets` has 39%):

| Variant | Mean time per call | Sets unchanged | Why not |
|---|---|---|---|
| One more solve for every move, which keeps the largest possible number of sets | +92% | 73% | far too slow; the slowest call went from 0.42 s to 2.16 s |
| The same for move 1 only | +19% | 73% | too slow |
| A smaller model of only the played tiles and the sets next to them, for move 1 | +12% to +16% | 70% to 71% | too slow; on average 8 sets and 41 tiles are "next to" the best move, so the model is not small |
| The put-back step, also allowed to use one more neighbouring set for the repair | +12% to +18% | 61% to 64% | too slow for the gain, and more code to explain |

So the step that is used keeps fewer sets than the best possible (73% on those positions), in exchange for costing almost nothing.

**Plain runs of the timing test** (first calls, all 2,716 positions, no cores chosen; the three runs were made at different times, so they do not compare the versions with each other):

| Run | mean | median | 95% | 99% | max | time-outs |
|---|---|---|---|---|---|---|
| Before the changes, 2026-12-07 | 28.2 ms | 11.4 | 106.7 | 191.9 | 347.2 | 0 |
| With the flag, before the sets, 2026-12-07 | 34.5 ms | 13.7 | 132.1 | 222.2 | 492.0 | 0 |
| Current code, 2026-12-08 | 43.1 ms | 16.7 | 157.8 | 321.5 | 690.2 | 0 |
| Current code with `--with-sets`, 2026-12-08 | 40.7 ms | 14.6 | 154.0 | 290.0 | 613.2 | 0 |

In the run of the current code without sets, by jokers in play: no joker 11.6 ms mean (max 204.2), one joker 34.2 ms (max 445.9), both jokers 84.7 ms (max 690.2). Initial-meld turns: 20.4 ms mean (max 351.1) without the sets and 13.5 ms (max 288.2) with them. The slowest calls are late-game tables with both jokers in play.

**In a `python:3.12-slim` container** on the same laptop (Linux, Python 3.12.16, highspy 1.15.1, the versions of the server image; 2026-12-08): all 71 tests pass. The timing test gave mean 26.2 ms, median 10.1, 95% 100.6, 99% 187.2, max 475.7 without the sets, and mean 28.5 ms, median 10.2, 95% 111.9, 99% 210.2, max 367.7 with `--with-sets`; no call ran out of time. Called from 8 threads at once, the agent gave the same answers as one call at a time on 240 test positions.

### Earlier history (measured 2026-12-05, not measured again)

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

## 9. How it was verified

The tests are in `test_rummikub_greedy.py` and the timing test is `bench_rummikub_greedy.py`; the commands to run them are in `greedy_advisor.md`.

| Evidence | Where |
|---|---|
| Index 0 has the same number of tiles and value sum as the original agent on all 2,716 fixture states | `Fixture`, and the timing script |
| Every returned move is legal by `rummikub_check` | every test that solves a position |
| Lists are in rank order, hold no repeated move, and have at most 5 entries | the same |
| On small hands the list equals the true best five, found by judging every selection of hand tiles with an exhaustive search; hands and boards include jokers | `BruteForceTopFive` |
| The five best scores agree with a dynamic program that works in a completely different way | `DynamicProgramCrossCheck` (`dp_reference_for_tests.py`, never used by the agent) |
| The same input gives the same output: states solved twice give identical answers, and all 2,716 positions gave identical answers under time limits of 1.5, 3 and 30 seconds | `Determinism`, and a separate full run (made on 2026-12-05, not repeated on 2026-12-08) |
| An illegal board raises `ValueError`, whatever the hand | `BoardValidation` |
| The limit is respected and a cut-short answer is a correct beginning of the full one | `TimeLimit` |
| `get_move` flags exactly the answers that were cut short, including `"Draw a tile"` for a position that has a move; a normal answer is not flagged; the flag of one call does not leak into the next | `TimeOutFlag` |
| With `board_sets` the moves and their order are identical, every board is legal, no board shows fewer of the table's sets than without, and an initial meld returns the table's sets as given | `BoardSets` |
| The leftover search lays out only legal sets of exactly the tiles given, stops at its step limit, and a put-back step with no time left returns the solver's board without setting the flag | `PutBack` |
| On all 2,716 fixture states the answers of the current code are identical to those of the code before the flag and before `board_sets`, in tiles played, tiles left, counts, value sums and order | paired run of 2026-12-08 (section 8) |
| `"Draw a tile"` when no move exists | `RuleScenarios` |

`fixtures/ilp_reference.json` holds the test positions: games of 2 to 4 players sampled equally from four stages of play (before the initial meld, early, middle, late), random positions, a stress set (both jokers in play, crowded tables, hands of up to 45 tiles) and small rule cases. `build_ilp_fixture.py` records how it was made.
