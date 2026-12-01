"""Tile types for the Rummikub move finder. Original by Gal Shoshan.

The finder counts tile *types* instead of physical tiles: a type is an index,
``color * 13 + (number - 1)`` for a real tile, with colors in the order of
``COLORS``, and ``52`` for the joker.
"""

from models import Tile, TileColor

COLORS = (TileColor.RED, TileColor.YELLOW, TileColor.BLUE, TileColor.BLACK)
NUM_COLORS = len(COLORS)
NUM_VALUES = 13
NUM_REAL = NUM_COLORS * NUM_VALUES
JOKER = NUM_REAL
NUM_TYPES = NUM_REAL + 1
MAX_COPIES = 2
JOKER_POINTS = 30

_COLOR_INDEX = {color: index for index, color in enumerate(COLORS)}


def tile_index(number, color):
    """Return the type index of a real tile.

    Args:
        number: Face value, ``1..13``.
        color: Colour index, ``0..3`` in ``COLORS`` order.
    """
    return color * NUM_VALUES + number - 1


def tile_value(index):
    """Return the face value ``1..13`` of a real tile type index."""
    return index % NUM_VALUES + 1


def type_of(tile: Tile) -> int:
    """Return the type index of a physical tile."""
    if tile.color == TileColor.JOKER or tile.value == 0:
        return JOKER
    return tile_index(tile.value, _COLOR_INDEX[tile.color])


def count_types(tiles):
    """Return a length-``NUM_TYPES`` list counting each type among ``tiles``."""
    counts = [0] * NUM_TYPES
    for tile in tiles:
        counts[type_of(tile)] += 1
    return counts
