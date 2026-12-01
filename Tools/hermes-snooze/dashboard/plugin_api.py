"""hermes-snooze Dashboard plugin: the app's Snoozed section, stored per profile.

Mounted at ``/api/plugins/hermes-snooze/``. The gateway's ``?profile=`` routing
already picks the profile whose plugin host serves a request, so the store lives
under that host's ``HERMES_HOME``; the ``profile`` field is accepted because the
contract carries it, but it is not used for partitioning (the gateway strips it
when a secondary profile's request is forwarded to its host).
"""

from __future__ import annotations

import importlib.util
import os
import sys
from pathlib import Path
from typing import Any, Optional

from fastapi import APIRouter, Depends, Query
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, StrictInt


def _load_sibling(filename: str, module_name: str) -> Any:
    """Load a file next to this one without relying on ``sys.path`` or a shared module name."""
    path = Path(__file__).resolve().with_name(filename)
    spec = importlib.util.spec_from_file_location(module_name, path)
    if spec is None or spec.loader is None:
        raise ImportError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = module
    try:
        spec.loader.exec_module(module)
    except BaseException:
        sys.modules.pop(module_name, None)
        raise
    return module


_store_module = _load_sibling("store.py", "hermes_snooze_store")
Store = _store_module.Store
ABSENT = _store_module.ABSENT
SCHEMA_VERSION = _store_module.SCHEMA_VERSION

router = APIRouter()


def _data_dir() -> Path:
    """This profile's plugin data directory."""
    override = os.environ.get("HERMES_SNOOZE_DATA_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    try:
        from hermes_constants import get_hermes_home

        home = Path(get_hermes_home())
    except Exception:
        env_home = os.environ.get("HERMES_HOME", "").strip()
        home = Path(env_home).expanduser() if env_home else Path.home() / ".hermes"
    return home / "plugin-data" / "hermes-snooze"


def get_store() -> Store:
    return Store(_data_dir())


class SnoozeRequest(BaseModel):
    profile: Optional[str] = None
    stable_id: str = Field(min_length=1)
    session_id: str = Field(min_length=1)
    until: Optional[StrictInt] = Field(default=None, ge=0)


class UnsnoozeRequest(BaseModel):
    profile: Optional[str] = None
    stable_id: str = Field(min_length=1)
    # Absent means "delete regardless"; null means "only while it is snoozed forever".
    expected_until: Optional[StrictInt] = Field(default=None, ge=0)


@router.get("/list")
def list_entries(
    profile: Optional[str] = Query(default=None),
    store: Store = Depends(get_store),
) -> dict[str, Any]:
    del profile  # the gateway's ?profile= routing chose this host; see the module docstring
    server_time, entries = store.snapshot()
    return {"schema_version": SCHEMA_VERSION, "server_time": server_time, "entries": entries}


@router.post("/snooze")
def snooze(body: SnoozeRequest, store: Store = Depends(get_store)) -> dict[str, Any]:
    entry = store.snooze(body.stable_id, body.session_id, body.until)
    return {"ok": True, "entry": entry}


@router.post("/unsnooze")
def unsnooze(body: UnsnoozeRequest, store: Store = Depends(get_store)) -> Any:
    expected = body.expected_until if "expected_until" in body.model_fields_set else ABSENT
    deleted, current = store.unsnooze(body.stable_id, expected)
    if current is not None:
        return JSONResponse(status_code=409, content={"ok": False, "current": current})
    return {"ok": True, "deleted": deleted}
