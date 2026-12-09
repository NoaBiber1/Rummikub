"""Put the table's own sets back into a board that the solver laid out.

The solver gets the board as loose tiles, so the board it returns for a move
is one legal arrangement, chosen with no regard for the sets that lay on the
table. A player then sees sets broken up and rebuilt for no reason. This
module rearranges such a board, without any solver, so that it shows as many
of the table's own sets as it can find. Which tiles the move plays is not
touched: the same tiles are only arranged differently.

The method, for the board of one move:

1. Start from the solver's board. All its sets are "free": they may still be
   taken apart. The table's sets that are on this board already are kept at
   once and are no longer free.
2. Take the other sets of the table one at a time, in table order. Take the
   set's tiles out of the free sets that hold them. Those sets are now
   broken: some of their tiles are left over.
3. Try to lay out the leftover tiles as legal sets, by a small trial-and-error
   search (``lay_out``). If that works, the table's set is kept and the new
   sets take the place of the broken ones. If not, nothing changes and the
   next set of the table is tried.

Every step turns one legal board into another legal board with the same
tiles, so the result is always legal, wherever the work stops. It is not
always the largest possible number of kept sets: a set is kept only when the
tiles left around it can be repaired on their own.

Here a tile is a type index (see ``rummikub_tiles``) and a set is a sequence
of type indices in display order.
"""

import time

from rummikub_melds import assemble, templates_by_tile
from rummikub_tiles import JOKER, NUM_REAL, NUM_TYPES

# The trial-and-error search gives up after this many steps. A step count,
# not a time: the same tiles always give the same answer.
SEARCH_STEP_LIMIT = 200


def put_back_board_sets(layouts, board_sets, deadline):
    """Return the board ``layouts`` rearranged to show the table's sets where it can.

    Args:
        layouts: The solver's board for one move: a list of sets.
        board_sets: The table's sets that are legal as they lie, in table order.
        deadline: A ``time.perf_counter()`` reading. When it is reached the
            work stops and ``layouts`` is returned exactly as it was given.

    Returns:
        A list of sets holding the same tiles as ``layouts``: the table's sets
        that were kept come first, in table order, and the other sets follow.
    """
    free_sets = [list(layout) for layout in layouts]
    is_kept = [False] * len(board_sets)

    # First the table's sets that are on the board already. They are set
    # aside before anything is taken apart, so the result never shows fewer
    # of the table's sets than the solver's board did.
    for number, board_set in enumerate(board_sets):
        position = _position_of_same_set(free_sets, board_set)
        if position is not None:
            del free_sets[position]
            is_kept[number] = True

    # Then the others, one at a time.
    for number, board_set in enumerate(board_sets):
        if is_kept[number]:
            continue
        if time.perf_counter() >= deadline:
            return layouts

        # Take the set's tiles out of the free sets. ``broken`` maps the
        # position of every set that lost a tile to the tiles it still has.
        broken = _take_tiles_out(free_sets, board_set)
        if broken is None:
            continue
        leftover = [0] * NUM_TYPES
        for tiles in broken.values():
            for tile in tiles:
                leftover[tile] += 1
        repaired_sets = lay_out(leftover)
        if repaired_sets is None:
            continue

        # The leftovers form legal sets: the table's set is kept.
        untouched = [tiles for position, tiles in enumerate(free_sets) if position not in broken]
        free_sets = untouched + [list(tiles) for tiles in repaired_sets]
        is_kept[number] = True

    kept_sets = [tuple(board_set) for number, board_set in enumerate(board_sets) if is_kept[number]]
    return kept_sets + [tuple(tiles) for tiles in free_sets]


def _position_of_same_set(free_sets, board_set):
    """Return the position of a free set that holds exactly the tiles of ``board_set``, or None."""
    wanted = sorted(board_set)
    for position, tiles in enumerate(free_sets):
        if len(tiles) == len(wanted) and sorted(tiles) == wanted:
            return position
    return None


def _take_tiles_out(free_sets, board_set):
    """Find the tiles of ``board_set`` in the free sets, breaking as few sets as possible.

    A tile is taken from a set that is broken already when one of those has
    it, and only otherwise from another free set. ``free_sets`` itself is not
    changed.

    Returns:
        A dict: the position of every broken set, and the tiles that set has
        left. ``None`` if some tile is in no free set.
    """
    broken = {}
    for tile in board_set:
        source = None
        for position, tiles in broken.items():
            if tile in tiles:
                source = position
                break
        if source is None:
            for position, tiles in enumerate(free_sets):
                if position not in broken and tile in tiles:
                    source = position
                    broken[position] = list(tiles)
                    break
        if source is None:
            return None
        broken[source].remove(tile)
    return broken


def lay_out(counts):
    """Lay out exactly the counted tiles as legal sets, or return None.

    Trial and error: the lowest tile has to lie in some set, so every
    template that contains it is tried in turn, a joker taking the place of
    each tile the template needs and the pile does not have. For each try the
    rest of the pile is laid out in the same way.

    Two things keep the search short. It gives up after
    ``SEARCH_STEP_LIMIT`` steps, and it never uses a joker in place of a tile
    that is in the pile. So ``None`` means "no layout was found", not "no
    layout exists".

    Args:
        counts: Per-type counts of the tiles, jokers included.

    Returns:
        A list of sets in display order (long runs in one piece), an empty
        list for an empty pile, or ``None``.
    """
    search = _LayoutSearch(counts)
    placed = search.place_all()
    if placed is None:
        return None
    return assemble(placed)


class _LayoutSearch:
    """The trial-and-error search of ``lay_out`` over one pile of tiles."""

    def __init__(self, counts):
        """Start with the whole pile and all the steps."""
        self._counts = list(counts)
        self._steps_left = SEARCH_STEP_LIMIT
        self._templates_with = templates_by_tile()

    def place_all(self):
        """Lay out everything still in the pile.

        Returns:
            A list of ``(template, layout)`` pairs, one per set, or ``None``
            if this pile cannot be laid out within the steps that are left.
        """
        lowest = self._lowest_tile()
        if lowest is None:
            # Nothing but jokers can be left, and a joker cannot lie alone.
            return [] if self._counts[JOKER] == 0 else None
        if self._steps_left == 0:
            return None
        self._steps_left -= 1
        for template in self._templates_with[lowest]:
            layout = self._take(template)
            if layout is None:
                continue
            rest = self.place_all()
            self._put_back(layout)
            if rest is not None:
                return [(template, layout)] + rest
            if self._steps_left == 0:
                return None
        return None

    def _lowest_tile(self):
        """Return the lowest real tile type in the pile, or None."""
        for tile in range(NUM_REAL):
            if self._counts[tile]:
                return tile
        return None

    def _take(self, template):
        """Take one copy of ``template`` from the pile, with jokers for the tiles it lacks.

        Returns:
            The layout taken, in display order, or ``None`` (and the pile
            unchanged) if the template needs more jokers than the pile has.
        """
        missing = 0
        for tile in template.layout:
            if not self._counts[tile]:
                missing += 1
        if missing > self._counts[JOKER]:
            return None
        layout = []
        for tile in template.layout:
            used = tile if self._counts[tile] else JOKER
            self._counts[used] -= 1
            layout.append(used)
        return tuple(layout)

    def _put_back(self, layout):
        """Return the tiles of ``layout`` to the pile."""
        for tile in layout:
            self._counts[tile] += 1
