"""Durable storage for the hermes-snooze Dashboard plugin.

One ``state.json`` per profile. The plugin host starts with ``HERMES_HOME`` set to
the profile it serves, so the file at ``plugin-data/hermes-snooze/state.json`` is
naturally isolated per profile.

Every read-modify-write runs under a sidecar ``flock`` and lands through a
temporary file, ``fsync`` and ``os.replace``: two gateway processes (or threads)
writing at the same time cannot lose an update or leave a half-written file.
"""

from __future__ import annotations

import fcntl
import json
import os
import tempfile
import threading
import time
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Callable, Iterator, Optional

SCHEMA_VERSION = 1
STATE_FILE = "state.json"
LOCK_FILE = "state.json.lock"
CORRUPT_PREFIX = "state.json.corrupt-"

# ``unsnooze`` without ``expected_until`` means "delete regardless"; ``None`` is a
# real expectation ("still snoozed forever") and must be distinguishable from it.
ABSENT = object()

_thread_locks: dict[str, threading.Lock] = {}
_thread_locks_guard = threading.Lock()


def _thread_lock(path: Path) -> threading.Lock:
    key = str(path.resolve(strict=False))
    with _thread_locks_guard:
        return _thread_locks.setdefault(key, threading.Lock())


def _is_timestamp(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def _is_entry(value: Any) -> bool:
    return (
        isinstance(value, dict)
        and isinstance(value.get("session_id"), str)
        and bool(value["session_id"])
        and _is_timestamp(value.get("since"))
        and _is_timestamp(value.get("updated_at"))
        and (value.get("until") is None or _is_timestamp(value.get("until")))
    )


def _public_entry(stable_id: str, record: dict[str, Any]) -> dict[str, Any]:
    return {
        "stable_id": stable_id,
        "session_id": record["session_id"],
        "since": record["since"],
        "until": record["until"],
        "updated_at": record["updated_at"],
    }


class Store:
    """The snoozed-chat records of one profile."""

    def __init__(self, data_dir: Path | str, clock: Callable[[], float] = time.time) -> None:
        self.data_dir = Path(data_dir)
        self.path = self.data_dir / STATE_FILE
        self.lock_path = self.data_dir / LOCK_FILE
        self._clock = clock

    def server_time(self) -> int:
        return int(self._clock())

    def snapshot(self) -> tuple[int, list[dict[str, Any]]]:
        """``(server_time, entries)`` read under one lock, so they agree."""
        with self._locked():
            server_time = self.server_time()
            return server_time, self._entries_locked()

    def entries(self) -> list[dict[str, Any]]:
        with self._locked():
            return self._entries_locked()

    def snooze(self, stable_id: str, session_id: str, until: Optional[int]) -> dict[str, Any]:
        """Create or update one record and return it; identical input changes nothing."""
        if not isinstance(stable_id, str) or not stable_id:
            raise ValueError("stable_id must be a non-empty string")
        if not isinstance(session_id, str) or not session_id:
            raise ValueError("session_id must be a non-empty string")
        if until is not None and not _is_timestamp(until):
            raise ValueError("until must be a non-negative integer or null")
        with self._locked():
            data = self._read_locked()
            now = self.server_time()
            existing = data.get(stable_id)
            if (
                existing is not None
                and existing["session_id"] == session_id
                and existing["until"] == until
            ):
                return _public_entry(stable_id, existing)
            record = {
                "session_id": session_id,
                "since": existing["since"] if existing is not None else now,
                "until": until,
                "updated_at": now,
            }
            data[stable_id] = record
            self._write_locked(data)
            return _public_entry(stable_id, record)

    def unsnooze(
        self, stable_id: str, expected_until: Any = ABSENT
    ) -> tuple[bool, Optional[dict[str, Any]]]:
        """Delete one record.

        Returns ``(deleted, current)``: ``(True, None)`` after a delete,
        ``(False, None)`` when the record was already gone, and ``(False, entry)``
        when ``expected_until`` did not match. A mismatch never deletes.
        """
        if not isinstance(stable_id, str) or not stable_id:
            raise ValueError("stable_id must be a non-empty string")
        if expected_until is not ABSENT and expected_until is not None and not _is_timestamp(expected_until):
            raise ValueError("expected_until must be a non-negative integer, null or absent")
        with self._locked():
            data = self._read_locked()
            existing = data.get(stable_id)
            if existing is None:
                return False, None
            if expected_until is not ABSENT and existing["until"] != expected_until:
                return False, _public_entry(stable_id, existing)
            del data[stable_id]
            self._write_locked(data)
            return True, None

    def _entries_locked(self) -> list[dict[str, Any]]:
        data = self._read_locked()
        return [_public_entry(stable_id, data[stable_id]) for stable_id in sorted(data)]

    @contextmanager
    def _locked(self) -> Iterator[None]:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        with _thread_lock(self.lock_path):
            with open(self.lock_path, "a+b") as handle:
                fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
                try:
                    yield
                finally:
                    fcntl.flock(handle.fileno(), fcntl.LOCK_UN)

    def _read_locked(self) -> dict[str, dict[str, Any]]:
        try:
            raw = self.path.read_text(encoding="utf-8-sig")
        except FileNotFoundError:
            return {}
        try:
            data = json.loads(raw)
        except ValueError:
            self._backup_corrupt()
            return {}
        if not isinstance(data, dict):
            self._backup_corrupt()
            return {}
        return {
            stable_id: record
            for stable_id, record in data.items()
            if isinstance(stable_id, str) and stable_id and _is_entry(record)
        }

    def _backup_corrupt(self) -> None:
        """Move an unreadable file aside so the next write starts clean and the data survives."""
        stamp = int(self._clock() * 1000)
        backup = self.data_dir / f"{CORRUPT_PREFIX}{stamp}"
        suffix = 0
        while backup.exists():
            suffix += 1
            backup = self.data_dir / f"{CORRUPT_PREFIX}{stamp}-{suffix}"
        os.replace(self.path, backup)

    def _write_locked(self, data: dict[str, dict[str, Any]]) -> None:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(prefix=".state-", suffix=".tmp", dir=self.data_dir)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(data, handle, ensure_ascii=False, indent=2, sort_keys=True)
                handle.write("\n")
                handle.flush()
                os.fsync(handle.fileno())
            os.chmod(tmp_name, 0o600)
            os.replace(tmp_name, self.path)
            dir_fd = os.open(self.data_dir, os.O_RDONLY)
            try:
                try:
                    os.fsync(dir_fd)
                except OSError:
                    pass  # the rename is already durable enough on filesystems that refuse this
            finally:
                os.close(dir_fd)
        except BaseException:
            try:
                os.unlink(tmp_name)
            except FileNotFoundError:
                pass
            raise
