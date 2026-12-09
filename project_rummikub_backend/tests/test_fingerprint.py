"""challenge_id / position_id must match the app's GameStateFingerprint.

The Flutter test test/fingerprint_parity_test.dart reads the same cases.
"""

import json
from pathlib import Path

import pytest

from challenge_scoring import challenge_id, position_fingerprint, position_id
from models import GameState

CASES = json.loads((Path(__file__).parent / "fixtures" / "fingerprint_cases.json").read_text(encoding="utf-8"))["cases"]


@pytest.mark.parametrize("case", CASES, ids=[case["name"] for case in CASES])
def test_ids_match_the_app(case):
    state = GameState.model_validate(case["state"])

    assert position_fingerprint(state) == case["canonical"]
    assert challenge_id(state, first_meld=case["first_meld"]) == case["challenge_id"]


def test_the_position_ignores_first_meld_and_ids():
    state = GameState.model_validate(CASES[0]["state"])
    renamed = GameState.model_validate(
        json.loads(json.dumps(CASES[0]["state"]).replace('"id": "', '"id": "other-'))
    )

    assert position_id(state) == position_id(renamed) == challenge_id(state)
