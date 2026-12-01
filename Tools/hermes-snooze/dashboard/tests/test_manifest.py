"""The manifest Hermes discovers, and the routes it mounts from the API file."""

from __future__ import annotations

import json
from pathlib import Path

import plugin_api
from fastapi import APIRouter

PLUGIN_DIR = Path(__file__).resolve().parents[1]
MANIFEST = PLUGIN_DIR / "manifest.json"


def manifest() -> dict:
    return json.loads(MANIFEST.read_text(encoding="utf-8"))


def test_manifest_is_parseable() -> None:
    assert isinstance(manifest(), dict)


def test_manifest_has_the_contract_fields() -> None:
    data = manifest()

    assert data["name"] == "hermes-snooze"
    assert isinstance(data["label"], str) and data["label"].strip()
    assert isinstance(data["version"], str) and data["version"].strip()
    assert isinstance(data["api"], str) and data["api"].strip()


def test_manifest_api_file_exists_inside_the_plugin() -> None:
    api = Path(manifest()["api"])

    assert not api.is_absolute()
    assert (PLUGIN_DIR / api).resolve().is_file()
    assert (PLUGIN_DIR / api).resolve().parent == PLUGIN_DIR


def test_manifest_registers_a_hidden_tab() -> None:
    tab = manifest()["tab"]

    assert tab["hidden"] is True


def test_api_module_exposes_the_contract_routes() -> None:
    assert isinstance(plugin_api.router, APIRouter)

    routes = {(route.path, tuple(sorted(route.methods))) for route in plugin_api.router.routes}
    assert ("/list", ("GET",)) in routes
    assert ("/snooze", ("POST",)) in routes
    assert ("/unsnooze", ("POST",)) in routes


def test_schema_version_is_one() -> None:
    assert plugin_api.SCHEMA_VERSION == 1
