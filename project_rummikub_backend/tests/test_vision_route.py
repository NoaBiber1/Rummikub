import pytest
from fastapi.testclient import TestClient

from conftest import AUTH
import main

client = TestClient(main.app, headers=AUTH)


@pytest.mark.parametrize(
    "weights, missing",
    [
        ({}, "DETECTOR_WEIGHTS and CLS_WEIGHTS"),
        ({"CLS_WEIGHTS": "cls.pt"}, "DETECTOR_WEIGHTS"),
        ({"DETECTOR_WEIGHTS": "det.pt"}, "CLS_WEIGHTS"),
    ],
)
def test_vision_without_both_weights_is_503(monkeypatch, weights, missing):
    monkeypatch.setattr(main, "_LOCAL_PIPELINE_AVAILABLE", True)
    for name in ("DETECTOR_WEIGHTS", "CLS_WEIGHTS"):
        monkeypatch.delenv(name, raising=False)
    for name, value in weights.items():
        monkeypatch.setenv(name, value)

    response = client.post("/vision/workflow", content=b"\xff\xd8", headers={"content-type": "image/jpeg"})

    assert response.status_code == 503
    assert response.json()["detail"].endswith(f"set {missing}.")


def test_vision_runs_the_local_pipeline_when_configured(monkeypatch):
    monkeypatch.setattr(main, "_LOCAL_PIPELINE_AVAILABLE", True)
    monkeypatch.setenv("DETECTOR_WEIGHTS", "det.pt")
    monkeypatch.setenv("CLS_WEIGHTS", "cls.pt")
    seen: list[bytes] = []

    def fake_recognize(image_bytes: bytes) -> dict:
        seen.append(image_bytes)
        return {"image": {"width": 1, "height": 1}, "predictions": []}

    monkeypatch.setattr(main, "_local_recognize", fake_recognize, raising=False)

    response = client.post("/vision/workflow", content=b"jpeg-bytes", headers={"content-type": "image/jpeg"})

    assert response.status_code == 200
    assert response.json()["predictions"] == []
    assert seen == [b"jpeg-bytes"]
