"""The HTTP contract: /list, /snooze and /unsnooze as INTERFACES.md describes them."""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Iterator

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

import plugin_api

PREFIX = "/api/plugins/hermes-snooze"
ENTRY_KEYS = {"stable_id", "session_id", "since", "until", "updated_at"}


class FakeClock:
    def __init__(self, now: int = 1764000000) -> None:
        self.now = now

    def __call__(self) -> float:
        return float(self.now)


@pytest.fixture
def clock() -> FakeClock:
    return FakeClock()


@pytest.fixture
def store(tmp_path: Path, clock: FakeClock):
    return plugin_api.Store(tmp_path, clock=clock)


@pytest.fixture
def client(store) -> Iterator[TestClient]:
    app = FastAPI()
    app.include_router(plugin_api.router, prefix=PREFIX)
    app.dependency_overrides[plugin_api.get_store] = lambda: store
    with TestClient(app) as test_client:
        yield test_client


def snooze(client: TestClient, **body):
    payload = {"profile": "paimon", "stable_id": "paimon:lineage", "session_id": "session-1"}
    payload.update(body)
    return client.post(f"{PREFIX}/snooze", json=payload)


def unsnooze(client: TestClient, **body):
    payload = {"profile": "paimon", "stable_id": "paimon:lineage"}
    payload.update(body)
    return client.post(f"{PREFIX}/unsnooze", json=payload)


def list_entries(client: TestClient, profile: str | None = "paimon") -> dict:
    params = {} if profile is None else {"profile": profile}
    response = client.get(f"{PREFIX}/list", params=params)
    assert response.status_code == 200
    return response.json()


def test_list_empty_returns_schema_and_server_time(client: TestClient, clock: FakeClock) -> None:
    body = list_entries(client)

    assert body == {"schema_version": 1, "server_time": clock.now, "entries": []}
    assert isinstance(body["server_time"], int)


def test_server_time_is_utc_epoch_seconds(tmp_path: Path) -> None:
    app = FastAPI()
    app.include_router(plugin_api.router, prefix=PREFIX)
    app.dependency_overrides[plugin_api.get_store] = lambda: plugin_api.Store(tmp_path)
    with TestClient(app) as test_client:
        server_time = list_entries(test_client)["server_time"]

    assert isinstance(server_time, int)
    assert abs(server_time - int(time.time())) <= 5


def test_snooze_returns_server_generated_entry(client: TestClient, clock: FakeClock) -> None:
    response = snooze(client, until=1764003600)

    assert response.status_code == 200
    body = response.json()
    assert body["ok"] is True
    entry = body["entry"]
    assert set(entry) == ENTRY_KEYS
    assert entry["stable_id"] == "paimon:lineage"
    assert entry["session_id"] == "session-1"
    assert entry["since"] == clock.now
    assert entry["until"] == 1764003600
    assert entry["updated_at"] == clock.now


def test_snooze_without_until_means_forever(client: TestClient) -> None:
    response = snooze(client)

    assert response.status_code == 200
    assert response.json()["entry"]["until"] is None


def test_snooze_with_null_until_means_forever(client: TestClient) -> None:
    response = snooze(client, until=None)

    assert response.status_code == 200
    assert response.json()["entry"]["until"] is None


def test_snooze_same_input_is_idempotent(client: TestClient, clock: FakeClock) -> None:
    first = snooze(client, until=1764003600).json()["entry"]
    clock.now += 60
    second = snooze(client, until=1764003600).json()["entry"]

    assert second == first
    assert list_entries(client)["entries"] == [first]


def test_snooze_changing_until_keeps_since(client: TestClient, clock: FakeClock) -> None:
    first = snooze(client, until=1764003600).json()["entry"]
    clock.now += 60
    second = snooze(client, until=1764007200).json()["entry"]

    assert second["since"] == first["since"]
    assert second["until"] == 1764007200
    assert second["updated_at"] == 1764000060


def test_list_returns_entries_in_stable_order(client: TestClient) -> None:
    snooze(client, stable_id="b")
    snooze(client, stable_id="a")

    entries = list_entries(client)["entries"]

    assert [entry["stable_id"] for entry in entries] == ["a", "b"]


def test_unsnooze_existing_entry(client: TestClient) -> None:
    snooze(client, until=1764003600)

    response = unsnooze(client, expected_until=1764003600)

    assert response.status_code == 200
    assert response.json() == {"ok": True, "deleted": True}
    assert list_entries(client)["entries"] == []


def test_unsnooze_missing_entry_returns_200_not_404(client: TestClient) -> None:
    response = unsnooze(client)

    assert response.status_code == 200
    assert response.json() == {"ok": True, "deleted": False}


def test_unsnooze_expected_until_mismatch_returns_409_with_current(client: TestClient) -> None:
    entry = snooze(client, until=1764003600).json()["entry"]

    response = unsnooze(client, expected_until=1764007200)

    assert response.status_code == 409
    assert response.json() == {"ok": False, "current": entry}
    assert list_entries(client)["entries"] == [entry]


def test_unsnooze_null_expected_until_matches_only_forever(client: TestClient) -> None:
    snooze(client, stable_id="forever")
    snooze(client, stable_id="timed", until=1764003600)

    forever = unsnooze(client, stable_id="forever", expected_until=None)
    timed = unsnooze(client, stable_id="timed", expected_until=None)

    assert forever.status_code == 200
    assert forever.json() == {"ok": True, "deleted": True}
    assert timed.status_code == 409
    assert timed.json()["current"]["until"] == 1764003600


def test_unsnooze_without_expected_until_deletes_regardless(client: TestClient) -> None:
    snooze(client, until=1764003600)

    response = unsnooze(client)

    assert response.status_code == 200
    assert response.json() == {"ok": True, "deleted": True}


def test_profile_is_accepted_but_optional(client: TestClient) -> None:
    assert list_entries(client, profile=None)["schema_version"] == 1
    assert list_entries(client, profile="paimon")["schema_version"] == 1

    without_profile = client.post(
        f"{PREFIX}/snooze",
        json={"stable_id": "no-profile", "session_id": "session"},
    )
    assert without_profile.status_code == 200
    assert without_profile.json()["ok"] is True


def test_missing_stable_id_is_rejected(client: TestClient) -> None:
    response = client.post(
        f"{PREFIX}/snooze",
        json={"profile": "paimon", "session_id": "session"},
    )

    assert response.status_code == 422


def test_non_integer_until_is_rejected(client: TestClient) -> None:
    response = snooze(client, until="tomorrow")

    assert response.status_code == 422


def test_non_integer_expected_until_is_rejected(client: TestClient) -> None:
    response = unsnooze(client, expected_until="tomorrow")

    assert response.status_code == 422


def test_negative_timestamps_are_rejected(client: TestClient) -> None:
    assert snooze(client, until=-1).status_code == 422
    assert unsnooze(client, expected_until=-1).status_code == 422


def test_state_is_written_as_a_map_keyed_by_stable_id(tmp_path, client: TestClient) -> None:
    snooze(client, until=1764003600)

    stored = json.loads((tmp_path / "state.json").read_text(encoding="utf-8"))

    assert list(stored) == ["paimon:lineage"]
    assert stored["paimon:lineage"] == {
        "session_id": "session-1",
        "since": 1764000000,
        "until": 1764003600,
        "updated_at": 1764000000,
    }


def test_data_dir_honours_the_test_override(monkeypatch, tmp_path: Path) -> None:
    monkeypatch.setenv("HERMES_SNOOZE_DATA_DIR", str(tmp_path / "override"))

    assert plugin_api._data_dir() == tmp_path / "override"


def test_data_dir_is_per_hermes_home(monkeypatch, tmp_path: Path) -> None:
    monkeypatch.delenv("HERMES_SNOOZE_DATA_DIR", raising=False)
    monkeypatch.setenv("HERMES_HOME", str(tmp_path / "home"))

    assert plugin_api._data_dir() == tmp_path / "home" / "plugin-data" / "hermes-snooze"
