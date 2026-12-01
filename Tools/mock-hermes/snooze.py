"""The `hermes-snooze` plugin's HTTP routes for the combined mock (docs/inbox.md §2a Snoozed).

The contract is `_brief/INTERFACES.md`: `GET /api/plugins/hermes-snooze/list?profile=`,
`POST .../snooze` and `POST .../unsnooze`, all with an explicit `profile`, UTC Unix seconds, and
a plugin that never says 404 for a missing record. The real plugin keeps one store per
`HERMES_HOME`; here every profile shares one dict keyed by profile and stable id.

- `--snoozed`: three of the gateway's chats are archived and set aside, for the acceptance check
  and screenshots: one back in 2 hours, one indefinitely, and one whose time has passed (the app
  brings it back on its first refresh).
- `--no-snooze`: no routes at all, so `GET /list` answers 404 as a gateway without the plugin.
- `POST /api/mock/snooze/reset`: the seeded records again, for UI tests.
"""

import time
from typing import Any

B: Any = None  # backend.py globals, installed on start (None-typed at module scope for pyright)
G: Any = None  # server.py module
ENABLED = {"installed": True, "seeded": False}

# (profile, stable_id) -> entry, in the plugin's shape.
RECORDS: dict[tuple[str, str], dict] = {}

SEEDED = [("api_1760_welcome", "Swift 6 migration plan", 2 * 3600),
          ("slack_5521", "Stand-up summary", None),
          ("cli_release_prep", "Release prep", -5 * 60)]


def install(backend_globals, gateway_module, installed=True, seed=False):
    global B, G
    B, G = backend_globals, gateway_module
    ENABLED["installed"] = installed
    if not installed:
        return
    B["HTTP_ROUTES"][("GET", "/api/plugins/hermes-snooze/list")] = list_records
    B["HTTP_ROUTES"][("POST", "/api/plugins/hermes-snooze/snooze")] = snooze
    B["HTTP_ROUTES"][("POST", "/api/plugins/hermes-snooze/unsnooze")] = unsnooze
    B["HTTP_ROUTES"][("POST", "/api/mock/snooze/reset")] = reset
    if seed:
        with B["LOCK"]:
            seed_records()


def profile_of(values) -> str:
    """The explicit profile; GET routes carry `parse_qs`'s list, POST routes a plain value."""
    value = values.get("profile")
    if isinstance(value, list):
        value = value[0] if value else None
    return str(value or "default")


def now_seconds() -> int:
    return int(time.time())


def entry(profile, stable_id):
    record = RECORDS.get((profile, stable_id))
    return dict(record) if record else None


def seed_records():
    """The three records, their chats archived as Hermes leaves them (`docs/inbox.md` §2a)."""
    now = now_seconds()
    RECORDS.clear()
    for stable_id, _, until in SEEDED:
        until_at = None if until is None else now + until
        # Set aside two hours ago: past reconciliation's grace, so the expired one comes back by
        # its own time, not as a chat someone else un-archived.
        since = now - 7200
        RECORDS[("default", stable_id)] = {
            "stable_id": stable_id, "session_id": stable_id, "profile": "default",
            "since": since, "until": until_at, "updated_at": since,
        }
        if G is not None:
            with G.LOCK:
                session = G.SESSIONS.get(stable_id)
                if session is not None:
                    session["archived"] = True
    ENABLED["seeded"] = True
    print(f"[snooze] seeded {len(SEEDED)} records", flush=True)


def reset(query, body):
    """Mock-only: the seeded records again (`docs/inbox.md` §7)."""
    with B["LOCK"]:
        seed_records()
    return 200, {"ok": True, "count": len(RECORDS)}


def list_records(query, body):
    profile = profile_of(query)
    with B["LOCK"]:
        rows = [dict(record) for (record_profile, _), record in RECORDS.items() if record_profile == profile]
    rows.sort(key=lambda r: (r["until"] if r["until"] is not None else float("inf"), -r["since"], r["stable_id"]))
    print(f"[snooze] list profile={profile} entries={len(rows)}", flush=True)
    return 200, {"schema_version": 1, "server_time": now_seconds(), "entries": rows}


def snooze(query, body):
    profile = profile_of(body)
    stable_id = str(body.get("stable_id") or "")
    if not stable_id:
        return 400, {"detail": "stable_id is required"}
    until = body.get("until")
    until = None if until is None else int(until)
    now = now_seconds()
    with B["LOCK"]:
        current = RECORDS.get((profile, stable_id))
        record = {
            "stable_id": stable_id,
            "session_id": str(body.get("session_id") or stable_id),
            "profile": profile,
            "since": current["since"] if current else now,
            "until": until,
            "updated_at": now,
        }
        RECORDS[(profile, stable_id)] = record
    print(f"[snooze] snooze profile={profile} stable_id={stable_id} until={until}", flush=True)
    return 200, {"ok": True, "entry": dict(record)}


def unsnooze(query, body):
    profile = profile_of(body)
    stable_id = str(body.get("stable_id") or "")
    with B["LOCK"]:
        current = RECORDS.get((profile, stable_id))
        if "expected_until" in body and current is not None:
            expected = body.get("expected_until")
            expected = None if expected is None else int(expected)
            if current["until"] != expected:
                print(f"[snooze] unsnooze conflict profile={profile} stable_id={stable_id}", flush=True)
                return 409, {"ok": False, "current": dict(current)}
        deleted = RECORDS.pop((profile, stable_id), None) is not None
    print(f"[snooze] unsnooze profile={profile} stable_id={stable_id} deleted={deleted}", flush=True)
    return 200, {"ok": True, "deleted": deleted}
