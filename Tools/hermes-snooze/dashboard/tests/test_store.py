"""The state file: timestamps, idempotency, optimistic delete, isolation, recovery and concurrency."""

from __future__ import annotations

import json
import multiprocessing
import threading
from pathlib import Path

import pytest

from store import ABSENT, Store


class FakeClock:
    def __init__(self, now: int = 1764000000) -> None:
        self.now = now

    def __call__(self) -> float:
        return float(self.now)


def make_store(tmp_path: Path, clock: FakeClock | None = None) -> Store:
    return Store(tmp_path, clock=clock or FakeClock())


def _write_worker(data_dir: str, worker: int, count: int, barrier) -> None:
    store = Store(Path(data_dir))
    barrier.wait()
    for index in range(count):
        store.snooze(f"worker-{worker}-{index}", f"sess-{worker}", None)


def _same_id_worker(data_dir: str, worker: int, count: int, barrier) -> None:
    store = Store(Path(data_dir))
    barrier.wait()
    for index in range(count):
        store.snooze("shared", f"sess-{worker}-{index}", 1764000000 + worker * 1000 + index)


def test_snooze_creates_entry_with_server_timestamps(tmp_path: Path) -> None:
    clock = FakeClock(1764000000)
    store = make_store(tmp_path, clock)

    entry = store.snooze("paimon:lineage-1", "session-1", 1764003600)

    assert entry == {
        "stable_id": "paimon:lineage-1",
        "session_id": "session-1",
        "since": 1764000000,
        "until": 1764003600,
        "updated_at": 1764000000,
    }
    assert store.entries() == [entry]


def test_snooze_until_null_means_forever(tmp_path: Path) -> None:
    store = make_store(tmp_path)

    entry = store.snooze("stable", "session", None)

    assert entry["until"] is None
    assert store.entries()[0]["until"] is None


def test_snooze_same_input_is_idempotent(tmp_path: Path) -> None:
    clock = FakeClock(1764000000)
    store = make_store(tmp_path, clock)

    first = store.snooze("stable", "session", 1764003600)
    clock.now += 60
    second = store.snooze("stable", "session", 1764003600)

    assert second == first
    assert store.entries() == [first]


def test_snooze_changed_until_keeps_since_and_moves_updated_at(tmp_path: Path) -> None:
    clock = FakeClock(1764000000)
    store = make_store(tmp_path, clock)
    first = store.snooze("stable", "session", 1764003600)

    clock.now += 60
    second = store.snooze("stable", "session", 1764007200)

    assert second["since"] == first["since"]
    assert second["until"] == 1764007200
    assert second["updated_at"] == 1764000060
    assert store.entries() == [second]


def test_snooze_new_session_id_for_same_lineage_keeps_since(tmp_path: Path) -> None:
    clock = FakeClock(1764000000)
    store = make_store(tmp_path, clock)
    first = store.snooze("stable", "session-before-compaction", None)

    clock.now += 5
    second = store.snooze("stable", "session-after-compaction", None)

    assert second["session_id"] == "session-after-compaction"
    assert second["since"] == first["since"]
    assert second["updated_at"] == 1764000005


def test_unsnooze_deletes_existing_entry(tmp_path: Path) -> None:
    store = make_store(tmp_path)
    store.snooze("stable", "session", 1764003600)

    deleted, current = store.unsnooze("stable", ABSENT)

    assert deleted is True
    assert current is None
    assert store.entries() == []


def test_unsnooze_missing_entry_is_not_an_error(tmp_path: Path) -> None:
    store = make_store(tmp_path)

    deleted, current = store.unsnooze("never-snoozed", ABSENT)

    assert deleted is False
    assert current is None


def test_unsnooze_matching_expected_until_deletes(tmp_path: Path) -> None:
    store = make_store(tmp_path)
    store.snooze("stable", "session", 1764003600)

    deleted, current = store.unsnooze("stable", 1764003600)

    assert deleted is True
    assert current is None
    assert store.entries() == []


def test_unsnooze_mismatched_expected_until_returns_current_and_keeps_entry(tmp_path: Path) -> None:
    store = make_store(tmp_path)
    entry = store.snooze("stable", "session", 1764003600)

    deleted, current = store.unsnooze("stable", 1764007200)

    assert deleted is False
    assert current == entry
    assert store.entries() == [entry]


def test_unsnooze_null_expected_until_only_matches_null(tmp_path: Path) -> None:
    store = make_store(tmp_path)
    forever = store.snooze("forever", "session", None)
    store.snooze("timed", "session", 1764003600)

    deleted, current = store.unsnooze("forever", None)
    assert deleted is True and current is None

    deleted, current = store.unsnooze("timed", None)
    assert deleted is False
    assert current is not None and current["until"] == 1764003600
    assert len(store.entries()) == 1
    assert forever["until"] is None


def test_entries_are_sorted_by_stable_id(tmp_path: Path) -> None:
    store = make_store(tmp_path)
    store.snooze("b", "s", None)
    store.snooze("a", "s", None)
    store.snooze("c", "s", None)

    assert [entry["stable_id"] for entry in store.entries()] == ["a", "b", "c"]


def test_snapshot_returns_consistent_server_time_and_entries(tmp_path: Path) -> None:
    clock = FakeClock(1764000000)
    store = make_store(tmp_path, clock)
    store.snooze("a", "s", None)

    clock.now = 1764000100
    server_time, entries = store.snapshot()

    assert server_time == 1764000100
    assert [entry["stable_id"] for entry in entries] == ["a"]


def test_corrupt_json_is_backed_up_and_reads_as_empty(tmp_path: Path) -> None:
    (tmp_path / "state.json").write_text("{ this is not json", encoding="utf-8")
    store = make_store(tmp_path)

    server_time, entries = store.snapshot()

    assert isinstance(server_time, int)
    assert entries == []
    backups = list(tmp_path.glob("state.json.corrupt-*"))
    assert len(backups) == 1
    assert backups[0].read_text(encoding="utf-8") == "{ this is not json"
    assert not (tmp_path / "state.json").exists()

    store.snooze("after-recovery", "session", None)
    assert [entry["stable_id"] for entry in store.entries()] == ["after-recovery"]


def test_non_object_root_is_backed_up_and_reads_as_empty(tmp_path: Path) -> None:
    (tmp_path / "state.json").write_text('["not", "a", "map"]', encoding="utf-8")
    store = make_store(tmp_path)

    assert store.entries() == []
    assert len(list(tmp_path.glob("state.json.corrupt-*"))) == 1


def test_invalid_records_are_dropped_and_valid_ones_kept(tmp_path: Path) -> None:
    (tmp_path / "state.json").write_text(
        json.dumps(
            {
                "good": {"session_id": "s", "since": 1, "until": None, "updated_at": 1},
                "bad-since": {"session_id": "s", "since": "yesterday", "until": None, "updated_at": 1},
                "bad-until": {"session_id": "s", "since": 1, "until": True, "updated_at": 1},
                "not-an-object": "nope",
            }
        ),
        encoding="utf-8",
    )
    store = make_store(tmp_path)

    assert [entry["stable_id"] for entry in store.entries()] == ["good"]


def test_profiles_are_isolated_by_data_dir(tmp_path: Path) -> None:
    paimon = Store(tmp_path / "paimon", clock=FakeClock())
    other = Store(tmp_path / "other", clock=FakeClock())

    paimon.snooze("paimon:lineage", "session-a", None)

    assert [entry["stable_id"] for entry in paimon.entries()] == ["paimon:lineage"]
    assert other.entries() == []


def test_rejects_empty_ids(tmp_path: Path) -> None:
    store = make_store(tmp_path)

    with pytest.raises(ValueError):
        store.snooze("", "session", None)
    with pytest.raises(ValueError):
        store.snooze("stable", "", None)
    with pytest.raises(ValueError):
        store.unsnooze("", ABSENT)


def test_rejects_bool_timestamps(tmp_path: Path) -> None:
    store = make_store(tmp_path)

    with pytest.raises(ValueError):
        store.snooze("stable", "session", True)


def test_rejects_negative_timestamps(tmp_path: Path) -> None:
    store = make_store(tmp_path)

    with pytest.raises(ValueError):
        store.snooze("stable", "session", -1)
    with pytest.raises(ValueError):
        store.unsnooze("stable", -1)


def test_concurrent_process_writes_lose_nothing(tmp_path: Path) -> None:
    if "fork" not in multiprocessing.get_all_start_methods():
        pytest.skip("fork start method is not available")
    context = multiprocessing.get_context("fork")
    workers, per_worker = 4, 25
    barrier = context.Barrier(workers)
    processes = [
        context.Process(target=_write_worker, args=(str(tmp_path), worker, per_worker, barrier))
        for worker in range(workers)
    ]
    for process in processes:
        process.start()
    for process in processes:
        process.join(timeout=60)

    assert [process.exitcode for process in processes] == [0] * workers
    entries = Store(tmp_path).entries()
    assert len(entries) == workers * per_worker
    assert len({entry["stable_id"] for entry in entries}) == workers * per_worker
    assert isinstance(json.loads((tmp_path / "state.json").read_text(encoding="utf-8")), dict)


def test_concurrent_writes_to_the_same_entry_leave_one_valid_record(tmp_path: Path) -> None:
    if "fork" not in multiprocessing.get_all_start_methods():
        pytest.skip("fork start method is not available")
    context = multiprocessing.get_context("fork")
    workers, per_worker = 4, 20
    barrier = context.Barrier(workers)
    processes = [
        context.Process(target=_same_id_worker, args=(str(tmp_path), worker, per_worker, barrier))
        for worker in range(workers)
    ]
    for process in processes:
        process.start()
    for process in processes:
        process.join(timeout=60)

    assert [process.exitcode for process in processes] == [0] * workers
    entries = Store(tmp_path).entries()
    assert len(entries) == 1
    entry = entries[0]
    assert entry["stable_id"] == "shared"
    assert entry["session_id"].startswith("sess-")
    assert isinstance(entry["since"], int)
    assert isinstance(entry["until"], int)
    assert isinstance(json.loads((tmp_path / "state.json").read_text(encoding="utf-8")), dict)


def test_concurrent_thread_writes_lose_nothing(tmp_path: Path) -> None:
    store = make_store(tmp_path)
    workers, per_worker = 8, 25

    def write(worker: int) -> None:
        for index in range(per_worker):
            store.snooze(f"thread-{worker}-{index}", f"sess-{worker}", None)

    threads = [threading.Thread(target=write, args=(worker,)) for worker in range(workers)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=60)

    entries = store.entries()
    assert len(entries) == workers * per_worker
    assert len({entry["stable_id"] for entry in entries}) == workers * per_worker
