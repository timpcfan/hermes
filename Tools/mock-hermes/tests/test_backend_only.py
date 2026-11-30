"""Backend-only mock tests (without `--gateway-port`):
- `file.attach` (data_url + path staging to disk, `@file:<path>`) and `pdf.attach`
- Backend REST shapes (top-level arrays / bare objects, no `data`/`jobs`/`job` wrappers):
  `/api/model/options`, `/api/skills`, `/api/skills/toggle`, `/api/tools/toolsets`,
  `/api/tools/toolsets/{name}`, `/api/cron/jobs*` (CRUD, pause, resume, trigger, runs)
- Fault injection: 401 (`no_cookie`), 404 (`No such API endpoint`), slow response
- 8642 traffic trap (`--api-server-trap-port`): records every hit and answers 500
"""

import base64
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request

from test_audio import Socket, free_port

HERE = os.path.dirname(os.path.abspath(__file__))
BACKEND = os.path.join(os.path.dirname(HERE), "backend.py")
TOKEN = "backend-only-test-token"


def wait_for(url, server):
    deadline = time.time() + 15
    while time.time() < deadline:
        try:
            urllib.request.urlopen(url, timeout=1)
            return
        except urllib.error.HTTPError:
            return
        except (urllib.error.URLError, ConnectionError, OSError):
            time.sleep(0.1)
    server.kill()
    raise RuntimeError(f"mock did not start at {url}")


def request_json(url, method="GET", body=None, token=TOKEN):
    headers = {"Accept": "application/json"}
    if token is not None:
        headers["X-Hermes-Session-Token"] = token
    data = None
    if body is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, json.loads(resp.read().decode())
    except urllib.error.HTTPError as err:
        raw = err.read().decode()
        return err.code, json.loads(raw) if raw else {}


def rpc_raw(sock, rid, method, params):
    sock.send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
    while True:
        frame = sock.recv()
        if frame is None:
            raise AssertionError("socket closed while waiting for RPC reply")
        if frame.get("id") == rid:
            return frame


def rpc_ok(sock, rid, method, params):
    frame = rpc_raw(sock, rid, method, params)
    if "error" in frame:
        raise AssertionError(f"unexpected RPC error for {method}: {frame['error']}")
    return frame["result"]


class BackendOnlyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.port = free_port()
        cls.trap_port = free_port()
        cls.base = f"http://127.0.0.1:{cls.port}"
        cls.server = subprocess.Popen(
            [
                sys.executable, "-I", BACKEND,
                "--port", str(cls.port),
                "--token", TOKEN,
                "--quiet-world",
                "--push-relay", "none",
                "--api-server-trap-port", str(cls.trap_port),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        wait_for(f"{cls.base}/api/status", cls.server)

    @classmethod
    def tearDownClass(cls):
        cls.server.terminate()
        cls.server.wait(timeout=10)

    def tearDown(self):
        request_json(
            f"{self.base}/api/mock/faults",
            method="POST",
            body={
                "unauth": False,
                "unauth_once": False,
                "unauth_once_paths": [],
                "unauth_once_cookie": False,
                "ws_4401": False,
                "unrouted": [],
                "slow": 0,
                "slow_paths": [],
            },
            token=None,
        )
        request_json(f"{self.base}/api/mock/trap-requests/reset", method="POST", body={}, token=None)
        request_json(f"{self.base}/api/mock/auth-stats/reset", method="POST", body={}, token=None)

    def _open_session(self):
        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        ready = sock.recv()
        self.assertEqual(ready["params"]["type"], "gateway.ready")
        created = rpc_ok(sock, "c1", "session.create", {"profile": "default", "title": "attach-test"})
        return sock, created["session_id"]

    def test_file_attach_data_url_and_path(self):
        sock, sid = self._open_session()
        try:
            payload = b"hello backend-only attachment\n"
            b64 = base64.b64encode(payload).decode()
            res = rpc_ok(sock, "f1", "file.attach", {
                "session_id": sid,
                "data_url": f"data:text/plain;base64,{b64}",
                "name": "notes.txt",
            })
            self.assertTrue(res["attached"])
            self.assertTrue(res["uploaded"])
            self.assertEqual(res["name"], "notes.txt")
            self.assertEqual(res["ref_text"], f"@file:{res['ref_path']}")
            staged = pathlib.Path(res["path"])
            self.assertTrue(staged.is_file())
            self.assertEqual(staged.read_bytes(), payload)

            with tempfile.NamedTemporaryFile(suffix=".md", delete=False) as handle:
                handle.write(b"# local file\n")
                src_path = handle.name
            try:
                res2 = rpc_ok(sock, "f2", "file.attach", {"session_id": sid, "path": src_path})
                self.assertTrue(res2["attached"])
                self.assertFalse(res2["uploaded"])
                self.assertTrue(res2["ref_text"].startswith("@file:"))
                self.assertEqual(pathlib.Path(res2["path"]).read_bytes(), b"# local file\n")
            finally:
                os.unlink(src_path)

            missing = rpc_raw(sock, "f3", "file.attach", {"session_id": sid})
            self.assertEqual(missing["error"]["code"], 4015)
        finally:
            sock.close()

    def test_pdf_attach_and_detach(self):
        sock, sid = self._open_session()
        try:
            pdf_b64 = base64.b64encode(b"%PDF-1.4\n%%EOF\n").decode()
            res = rpc_ok(sock, "p1", "pdf.attach", {
                "session_id": sid,
                "content_base64": pdf_b64,
                "filename": "spec.pdf",
            })
            self.assertTrue(res["attached"])
            self.assertEqual(res["filename"], "spec.pdf")
            self.assertEqual(res["pages_attached"], 2)
            self.assertEqual(len(res["pages"]), 2)
            for page in res["pages"]:
                self.assertTrue(pathlib.Path(page["path"]).is_file())

            detached = rpc_ok(sock, "p2", "image.detach", {"session_id": sid, "path": res["pages"][0]["path"]})
            self.assertTrue(detached["detached"])
            self.assertEqual(detached["count"], 1)

            err = rpc_raw(sock, "p3", "pdf.attach", {
                "session_id": sid,
                "content_base64": pdf_b64,
                "filename": "nopdftoppm.pdf",
            })
            self.assertEqual(err["error"]["code"], 5028)
        finally:
            sock.close()

    def test_model_options_route(self):
        status, data = request_json(f"{self.base}/api/model/options?include_unconfigured=false")
        self.assertEqual(status, 200)
        self.assertEqual(data["provider"], "openrouter")
        self.assertEqual(data["model"], "anthropic/claude-sonnet-4.6")
        self.assertIsInstance(data["providers"], list)
        self.assertGreaterEqual(len(data["providers"]), 2)

    def test_skills_list_and_toggle(self):
        status, skills = request_json(f"{self.base}/api/skills")
        self.assertEqual(status, 200)
        self.assertIsInstance(skills, list)
        by_name = {row["name"]: row for row in skills}
        self.assertIn("github-pr-workflow", by_name)
        self.assertIn("enabled", by_name["github-pr-workflow"])
        self.assertIn("locked", by_name["github-pr-workflow"])
        self.assertIn("usage", by_name["github-pr-workflow"])
        self.assertIn("provenance", by_name["github-pr-workflow"])
        self.assertTrue(by_name["github-pr-workflow"]["enabled"])
        self.assertFalse(by_name["blogwatcher"]["enabled"])

        status, toggled = request_json(
            f"{self.base}/api/skills/toggle",
            method="PUT",
            body={"name": "github-pr-workflow", "enabled": False, "profile": "default"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(toggled, {"ok": True, "name": "github-pr-workflow", "enabled": False})

        status, after = request_json(f"{self.base}/api/skills?profile=default")
        self.assertEqual(status, 200)
        self.assertFalse({row["name"]: row for row in after}["github-pr-workflow"]["enabled"])

        # Restore
        request_json(
            f"{self.base}/api/skills/toggle",
            method="PUT",
            body={"name": "github-pr-workflow", "enabled": True, "profile": "default"},
        )

    def test_toolsets_list_and_toggle(self):
        status, toolsets = request_json(f"{self.base}/api/tools/toolsets")
        self.assertEqual(status, 200)
        self.assertIsInstance(toolsets, list)
        by_name = {row["name"]: row for row in toolsets}
        self.assertTrue(by_name["core"]["enabled"])
        self.assertFalse(by_name["browser"]["enabled"])

        status, toggled = request_json(
            f"{self.base}/api/tools/toolsets/browser",
            method="PUT",
            body={"enabled": True, "profile": "default"},
        )
        self.assertEqual(status, 200)
        self.assertTrue(toggled["ok"])
        self.assertEqual(toggled["name"], "browser")
        self.assertTrue(toggled["enabled"])

        status, after = request_json(f"{self.base}/api/tools/toolsets?profile=default")
        self.assertTrue({row["name"]: row for row in after}["browser"]["enabled"])

        # Unknown toolset returns 400
        status, bad = request_json(
            f"{self.base}/api/tools/toolsets/nonexistent",
            method="PUT",
            body={"enabled": True},
        )
        self.assertEqual(status, 400)
        self.assertIn("Unknown toolset", bad["detail"])

        # Restore
        request_json(f"{self.base}/api/tools/toolsets/browser", method="PUT", body={"enabled": False, "profile": "default"})

    def test_cron_crud_and_lifecycle(self):
        status, jobs = request_json(f"{self.base}/api/cron/jobs?profile=default")
        self.assertEqual(status, 200)
        self.assertIsInstance(jobs, list)
        self.assertTrue(any(j["id"] == "job_brief" for j in jobs))

        status, created = request_json(
            f"{self.base}/api/cron/jobs?profile=default",
            method="POST",
            body={"name": "Hydrate", "schedule": "every 2h", "prompt": "Drink water", "skills": ["arxiv"]},
        )
        self.assertEqual(status, 200)
        self.assertNotIn("job", created)
        jid = created["id"]
        self.assertEqual(created["name"], "Hydrate")
        self.assertTrue(created["enabled"])
        self.assertEqual(created["skills"], ["arxiv"])

        status, updated = request_json(
            f"{self.base}/api/cron/jobs/{jid}?profile=default",
            method="PUT",
            body={"updates": {"name": "Hydrate often", "schedule": "every 1h"}},
        )
        self.assertEqual(status, 200)
        self.assertEqual(updated["name"], "Hydrate often")
        self.assertEqual(updated["schedule_display"], "every 1h")

        status, paused = request_json(f"{self.base}/api/cron/jobs/{jid}/pause?profile=default", method="POST", body={})
        self.assertEqual(status, 200)
        self.assertFalse(paused["enabled"])
        self.assertEqual(paused["state"], "paused")

        status, resumed = request_json(f"{self.base}/api/cron/jobs/{jid}/resume?profile=default", method="POST", body={})
        self.assertEqual(status, 200)
        self.assertTrue(resumed["enabled"])
        self.assertEqual(resumed["state"], "scheduled")

        status, triggered = request_json(f"{self.base}/api/cron/jobs/{jid}/trigger?profile=default", method="POST", body={})
        self.assertEqual(status, 200)
        self.assertEqual(triggered["id"], jid)
        self.assertEqual(triggered["last_status"], "ok")

        status, runs = request_json(f"{self.base}/api/cron/jobs/{jid}/runs?profile=default&limit=5")
        self.assertEqual(status, 200)
        self.assertGreaterEqual(len(runs["runs"]), 1)

        status, deleted = request_json(f"{self.base}/api/cron/jobs/{jid}?profile=default", method="DELETE")
        self.assertEqual(status, 200)
        self.assertTrue(deleted["ok"])

        status, gone = request_json(f"{self.base}/api/cron/jobs/{jid}?profile=default")
        self.assertEqual(status, 404)
        self.assertEqual(gone["detail"], "Job not found")

    def test_fault_injection_modes(self):
        # 401 no_cookie
        request_json(f"{self.base}/api/mock/faults", method="POST", body={"unauth": True}, token=None)
        status, body = request_json(f"{self.base}/api/skills")
        self.assertEqual(status, 401)
        self.assertEqual(body["reason"], "no_cookie")
        # /api/status stays reachable
        status, _ = request_json(f"{self.base}/api/status", token=None)
        self.assertEqual(status, 200)

        # 404 unrouted path
        request_json(f"{self.base}/api/mock/faults", method="POST", body={"unauth": False, "unrouted": ["/api/skills"]}, token=None)
        status, body = request_json(f"{self.base}/api/skills")
        self.assertEqual(status, 404)
        self.assertIn("No such API endpoint", body["detail"])
        # Other routes stay unaffected
        status, toolsets = request_json(f"{self.base}/api/tools/toolsets")
        self.assertEqual(status, 200)
        self.assertIsInstance(toolsets, list)

        # Slow response
        request_json(f"{self.base}/api/mock/faults", method="POST", body={"unrouted": [], "slow": 0.25, "slow_paths": ["/api/skills"]}, token=None)
        t0 = time.monotonic()
        status, _ = request_json(f"{self.base}/api/skills")
        elapsed = time.monotonic() - t0
        self.assertEqual(status, 200)
        self.assertGreaterEqual(elapsed, 0.2)

    def test_api_server_trap_records_and_returns_500(self):
        status, report = request_json(f"{self.base}/api/mock/trap-requests", token=None)
        self.assertEqual(status, 200)
        self.assertEqual(report["count"], 0)

        trap_status, trap_body = request_json(f"http://127.0.0.1:{self.trap_port}/v1/skills", token=None)
        self.assertEqual(trap_status, 500)
        self.assertEqual(trap_body["error"]["code"], "api_server_trap")

        status, report = request_json(f"{self.base}/api/mock/trap-requests", token=None)
        self.assertEqual(status, 200)
        self.assertEqual(report["count"], 1)
        self.assertEqual(report["requests"][0]["path"], "/v1/skills")

        status, reset = request_json(f"{self.base}/api/mock/trap-requests/reset", method="POST", body={}, token=None)
        self.assertEqual(status, 200)
        self.assertEqual(reset["count"], 0)

    def test_env_fault_injection_startup(self):
        port = free_port()
        env = dict(os.environ)
        env["HERMES_MOCK_INJECT_UNROUTED"] = "/api/cron/jobs"
        proc = subprocess.Popen(
            [sys.executable, "-I", BACKEND, "--port", str(port), "--token", TOKEN, "--quiet-world", "--push-relay", "none"],
            env=env,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            wait_for(f"http://127.0.0.1:{port}/api/status", proc)
            status, body = request_json(f"http://127.0.0.1:{port}/api/cron/jobs")
            self.assertEqual(status, 404)
            self.assertIn("No such API endpoint", body["detail"])
        finally:
            proc.terminate()
            proc.wait(timeout=10)

    def test_inject_4401_closes_websocket_with_4401(self):
        # One-shot ws_4401 countdown via /api/mock/faults: first socket closes 4401, second connects.
        request_json(f"{self.base}/api/mock/faults", method="POST", body={"ws_4401": 1}, token=None)
        sock1 = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            self.assertIsNone(sock1.recv())
            self.assertEqual(sock1.close_code, 4401)
        finally:
            sock1.close()

        sock2 = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            ready = sock2.recv()
            self.assertEqual(ready["params"]["type"], "gateway.ready")
        finally:
            sock2.close()

        # Startup CLI flag `--inject-4401`
        port = free_port()
        proc = subprocess.Popen(
            [
                sys.executable, "-I", BACKEND,
                "--port", str(port),
                "--token", TOKEN,
                "--quiet-world",
                "--push-relay", "none",
                "--inject-4401",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            wait_for(f"http://127.0.0.1:{port}/api/status", proc)
            sock = Socket(port, f"/api/ws?token={TOKEN}")
            try:
                self.assertIsNone(sock.recv())
                self.assertEqual(sock.close_code, 4401)
            finally:
                sock.close()
        finally:
            proc.terminate()
            proc.wait(timeout=10)

    def test_unauth_once_returns_401_then_200_and_optional_set_cookie(self):
        # First request 401, second 200
        request_json(f"{self.base}/api/mock/faults", method="POST", body={"unauth_once": True}, token=None)
        status1, body1 = request_json(f"{self.base}/api/skills")
        self.assertEqual(status1, 401)
        self.assertEqual(body1["reason"], "no_cookie")

        status2, body2 = request_json(f"{self.base}/api/skills")
        self.assertEqual(status2, 200)
        self.assertIsInstance(body2, list)

        # Countdown N=2 with Set-Cookie attached on 401
        request_json(
            f"{self.base}/api/mock/faults",
            method="POST",
            body={"unauth_once": 2, "unauth_once_cookie": True},
            token=None,
        )
        for _ in range(2):
            req = urllib.request.Request(
                f"{self.base}/api/skills",
                headers={"Accept": "application/json", "X-Hermes-Session-Token": TOKEN},
            )
            with self.assertRaises(urllib.error.HTTPError) as ctx:
                urllib.request.urlopen(req, timeout=10)
            self.assertEqual(ctx.exception.code, 401)
            set_cookie = ctx.exception.headers.get("Set-Cookie") or ""
            self.assertIn("hermes_session_at=refreshed-", set_cookie)

        status3, body3 = request_json(f"{self.base}/api/skills")
        self.assertEqual(status3, 200)
        self.assertIsInstance(body3, list)

        # Startup CLI flag `--inject-unauth-once`
        port = free_port()
        proc = subprocess.Popen(
            [
                sys.executable, "-I", BACKEND,
                "--port", str(port),
                "--token", TOKEN,
                "--quiet-world",
                "--push-relay", "none",
                "--inject-unauth-once",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            wait_for(f"http://127.0.0.1:{port}/api/status", proc)
            s1, _ = request_json(f"http://127.0.0.1:{port}/api/skills")
            s2, _ = request_json(f"http://127.0.0.1:{port}/api/skills")
            self.assertEqual(s1, 401)
            self.assertEqual(s2, 200)
        finally:
            proc.terminate()
            proc.wait(timeout=10)

    def test_ws_ticket_increments_and_auth_stats_tracks_hits(self):
        status1, t1 = request_json(f"{self.base}/api/auth/ws-ticket", method="POST", body={})
        status2, t2 = request_json(f"{self.base}/api/auth/ws-ticket", method="POST", body={})
        self.assertEqual(status1, 200)
        self.assertEqual(status2, 200)
        self.assertNotEqual(t1["ticket"], t2["ticket"])
        seq1 = int(t1["ticket"].split("-")[2])
        seq2 = int(t2["ticket"].split("-")[2])
        self.assertEqual(seq2, seq1 + 1)

        # Start page hit increments auth-stats
        with urllib.request.urlopen(f"{self.base}/", timeout=10) as resp:
            self.assertEqual(resp.status, 200)
        status, stats = request_json(f"{self.base}/api/mock/auth-stats", token=None)
        self.assertEqual(status, 200)
        self.assertEqual(stats["ws_ticket_hits"], 2)
        self.assertEqual(stats["start_page_hits"], 1)

    def test_backend_only_socket_tools_and_toolsets_list(self):
        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            ready = sock.recv()
            self.assertEqual(ready["params"]["type"], "gateway.ready")
            tools = rpc_ok(sock, "tl1", "tools.list", {})
            toolset_rows = tools["toolsets"]
            self.assertTrue(any("widget" in (row.get("tools") or []) for row in toolset_rows))
            toolsets = rpc_ok(sock, "tl2", "toolsets.list", {})
            self.assertTrue(any(row["name"] == "core" for row in toolsets["toolsets"]))
            bad = rpc_raw(sock, "tl3", "tools.list", {"profile": "default"})
            self.assertEqual(bad["error"]["code"], 4000)
        finally:
            sock.close()

    def test_backend_only_sessions_paging_and_transcript(self):
        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            ready = sock.recv()
            self.assertEqual(ready["params"]["type"], "gateway.ready")
            c1 = rpc_ok(sock, "s1", "session.create", {"profile": "default", "title": "Paging Chat A"})
            c2 = rpc_ok(sock, "s2", "session.create", {"profile": "default", "title": "Paging Chat B"})
            self.assertTrue(c1["stored_session_id"])
            self.assertTrue(c2["stored_session_id"])
            # Materialize minted sessions in STORED (mirrors `_resume_materialize_minted`).
            rpc_ok(sock, "r1", "session.resume", {"session_id": c1["stored_session_id"], "profile": "default"})
            rpc_ok(sock, "r2", "session.resume", {"session_id": c2["stored_session_id"], "profile": "default"})
        finally:
            sock.close()

        status1, page1 = request_json(f"{self.base}/api/sessions?order=recent&limit=2&offset=0&profile=default")
        self.assertEqual(status1, 200)
        self.assertEqual(len(page1["sessions"]), 2)
        self.assertGreaterEqual(page1["total"], 3)
        self.assertEqual(page1["limit"], 2)
        self.assertEqual(page1["offset"], 0)

        status2, page2 = request_json(f"{self.base}/api/sessions?order=recent&limit=2&offset=2&profile=default")
        self.assertEqual(status2, 200)
        self.assertGreaterEqual(len(page2["sessions"]), 1)
        ids1 = {s["id"] for s in page1["sessions"]}
        ids2 = {s["id"] for s in page2["sessions"]}
        self.assertTrue(ids1.isdisjoint(ids2))

        # Limit > 100 rejected with 422 just like real backend (`le=100`).
        status_bad, _ = request_json(f"{self.base}/api/sessions?order=recent&limit=101&offset=0")
        self.assertEqual(status_bad, 422)

        # Transcript read for a listed session works over backend.
        sid = next(s["id"] for s in page1["sessions"] + page2["sessions"] if s.get("title") == "Swift 6 migration plan")
        status_t, transcript = request_json(
            f"{self.base}/api/sessions/{sid}/messages?limit=8&offset=0&order=latest&include_compacted=true&profile=default"
        )
        self.assertEqual(status_t, 200)
        self.assertEqual(transcript["session_id"], sid)
        self.assertGreaterEqual(len(transcript["messages"]), 2)

    def test_backend_only_normal_chat_history_turn_steer_and_stop(self):
        # 1) List sessions and open stored history via backend REST (no API key).
        status_list, page = request_json(f"{self.base}/api/sessions?order=recent&limit=20&offset=0&profile=default")
        self.assertEqual(status_list, 200)
        self.assertGreaterEqual(len(page["sessions"]), 1)
        sid = next(s["id"] for s in page["sessions"] if s.get("title") == "Swift 6 migration plan")

        status_hist, hist = request_json(
            f"{self.base}/api/sessions/{sid}/messages?limit=150&offset=0&order=latest&include_compacted=true&profile=default"
        )
        self.assertEqual(status_hist, 200)
        initial_count = len(hist["messages"])
        self.assertGreaterEqual(initial_count, 2)

        def rpc_collecting(sock, rid, method, params):
            sock.send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
            buffered = []
            while True:
                frame = sock.recv()
                self.assertIsNotNone(frame)
                if frame.get("id") == rid:
                    self.assertNotIn("error", frame, frame)
                    return frame["result"], buffered
                buffered.append(frame)

        def drain_until(sock, predicate, seed=None, timeout=15):
            events = list(seed or [])
            for f in events:
                if predicate(f):
                    return events
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                frame = sock.recv()
                if frame is None:
                    break
                events.append(frame)
                if predicate(frame):
                    return events
            raise AssertionError(f"timed out waiting for event; saw {len(events)} frames")

        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            ready = sock.recv()
            self.assertEqual(ready["params"]["type"], "gateway.ready")

            # 2) Attach via session.resume and submit a normal text turn.
            resumed, _ = rpc_collecting(sock, "p2c-r1", "session.resume", {
                "session_id": sid, "profile": "default", "omit_messages": True,
            })
            runtime = resumed["session_id"]
            self.assertTrue(runtime)

            submitted, pre = rpc_collecting(sock, "p2c-p1", "prompt.submit", {
                "session_id": runtime, "text": "hello backend-only", "queued": True,
            })
            self.assertEqual(submitted.get("status"), "streaming")
            events = drain_until(
                sock,
                lambda f: f.get("params", {}).get("type") == "session.info"
                and f.get("params", {}).get("payload", {}).get("running") is False,
                seed=pre,
            )
            event_types = [f.get("params", {}).get("type") for f in events if f.get("method") == "event"]
            self.assertIn("message.complete", event_types)

            # History read back via backend REST includes the new turn.
            status_after, after = request_json(
                f"{self.base}/api/sessions/{sid}/messages?limit=150&offset=0&order=latest&include_compacted=true&profile=default"
            )
            self.assertEqual(status_after, 200)
            self.assertGreater(len(after["messages"]), initial_count)

            # 3) Submit a slow turn, steer it mid-turn, then stop via session.interrupt.
            submitted2, pre2 = rpc_collecting(sock, "p2c-p2", "prompt.submit", {
                "session_id": runtime, "text": "slow backend turn", "queued": True,
            })
            self.assertEqual(submitted2.get("status"), "streaming")
            drain_until(
                sock,
                lambda f: f.get("params", {}).get("type") in ("tool.start", "message.delta"),
                seed=pre2,
            )
            time.sleep(0.55)  # past mock's 0.5s agent_build_s window
            steered, pre_steer = rpc_collecting(sock, "p2c-st1", "session.steer", {
                "session_id": runtime, "text": "focus on tests",
            })
            self.assertEqual(steered.get("status"), "queued")

            interrupted, pre_stop = rpc_collecting(sock, "p2c-i1", "session.interrupt", {
                "session_id": runtime,
            })
            self.assertTrue(interrupted.get("interrupted", True))
            stop_events = drain_until(
                sock,
                lambda f: f.get("params", {}).get("type") == "session.info"
                and f.get("params", {}).get("payload", {}).get("running") is False,
                seed=pre_steer + pre_stop,
            )
            stop_types = [f.get("params", {}).get("type") for f in stop_events if f.get("method") == "event"]
            self.assertIn("session.info", stop_types)
        finally:
            sock.close()

        # 4) Assert zero requests reached the 8642 trap port.
        status_trap, trap = request_json(f"{self.base}/api/mock/trap-requests", token=None)
        self.assertEqual(status_trap, 200)
        self.assertEqual(trap["count"], 0, trap)

    def test_backend_only_session_mutations_rename_pin_archive_fork_and_delete(self):
        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            ready = sock.recv()
            self.assertEqual(ready["params"]["type"], "gateway.ready")
            created = rpc_ok(sock, "m-c1", "session.create", {"profile": "default", "title": "Row Ops Chat"})
            sid = created["stored_session_id"]
            rpc_ok(sock, "m-r1", "session.resume", {"session_id": sid, "profile": "default"})
            # Add a turn so fork copies real messages.
            rpc_ok(sock, "m-p1", "prompt.submit", {"session_id": created["session_id"], "text": "hello row ops", "queued": True})
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                frame = sock.recv()
                self.assertIsNotNone(frame)
                if (frame.get("params", {}).get("type") == "session.info"
                        and frame.get("params", {}).get("payload", {}).get("running") is False):
                    break

            def fenced_patch(target_id, **fields):
                st_snap, snap = request_json(f"{self.base}/api/sessions/{target_id}/mutation-snapshot?profile=default")
                self.assertEqual(st_snap, 200)
                self.assertTrue(snap["exists"])
                body = {
                    "profile": "default",
                    "request_id": f"req-{time.time_ns()}",
                    "expected_revision": snap["runtime_revision"],
                    "expected_generation": snap["runtime_generation"],
                    **fields,
                }
                return request_json(f"{self.base}/api/sessions/{target_id}", method="PATCH", body=body)

            # Missing fencing identity is rejected with 409.
            st_unfenced, err_unfenced = request_json(
                f"{self.base}/api/sessions/{sid}", method="PATCH", body={"title": "Unfenced"}
            )
            self.assertEqual(st_unfenced, 409)
            self.assertEqual(err_unfenced["detail"], "mutation_identity_required")

            # 1) Rename
            st_ren, ren = fenced_patch(sid, title="Renamed Row Ops")
            self.assertEqual(st_ren, 200)
            self.assertTrue(ren["ok"])
            self.assertEqual(ren["title"], "Renamed Row Ops")
            st_get, detail = request_json(f"{self.base}/api/sessions/{sid}?profile=default")
            self.assertEqual(st_get, 200)
            self.assertEqual(detail["title"], "Renamed Row Ops")

            # 2) Pin & unpin
            st_pin, pin = fenced_patch(sid, pinned=True)
            self.assertEqual(st_pin, 200)
            self.assertTrue(pin["pinned"])
            _, detail_pinned = request_json(f"{self.base}/api/sessions/{sid}?profile=default")
            self.assertTrue(detail_pinned["pinned"])

            st_unpin, unpin = fenced_patch(sid, pinned=False)
            self.assertEqual(st_unpin, 200)
            self.assertFalse(unpin["pinned"])

            # 3) Archive & unarchive (archived row hidden from default list, returns on unarchive)
            st_arch, arch = fenced_patch(sid, archived=True)
            self.assertEqual(st_arch, 200)
            self.assertTrue(arch["archived"])
            _, listed_arch = request_json(f"{self.base}/api/sessions?order=recent&limit=50&offset=0&profile=default")
            self.assertFalse(any(row["id"] == sid for row in listed_arch["sessions"]))

            st_unarch, unarch = fenced_patch(sid, archived=False)
            self.assertEqual(st_unarch, 200)
            self.assertFalse(unarch["archived"])
            _, listed_back = request_json(f"{self.base}/api/sessions?order=recent&limit=50&offset=0&profile=default")
            self.assertTrue(any(row["id"] == sid for row in listed_back["sessions"]))

            # 4) Unread / read mark
            st_unr, unr = fenced_patch(sid, unread=True)
            self.assertEqual(st_unr, 200)
            self.assertTrue(unr["unread"])
            st_rd, rd = fenced_patch(sid, unread=False)
            self.assertEqual(st_rd, 200)
            self.assertFalse(rd["unread"])

            # 5) Fork via WS session.branch_stored
            branched = rpc_ok(sock, "m-br1", "session.branch_stored", {
                "parent_session_id": sid,
                "profile": "default",
                "omit_messages": True,
            })
            branch_id = branched["stored_session_id"]
            self.assertTrue(branch_id)
            self.assertNotEqual(branch_id, sid)
            self.assertEqual(branched["parent_session_id"], sid)
            self.assertGreaterEqual(branched["message_count"], 2)
            st_bhist, bhist = request_json(
                f"{self.base}/api/sessions/{branch_id}/messages?limit=50&offset=0&order=latest&include_compacted=true&profile=default"
            )
            self.assertEqual(st_bhist, 200)
            self.assertGreaterEqual(len(bhist["messages"]), 2)

            # 6) Delete both branch and original session
            st_del_b, del_b = request_json(f"{self.base}/api/sessions/{branch_id}?profile=default", method="DELETE")
            self.assertEqual(st_del_b, 200)
            self.assertTrue(del_b["ok"])

            st_del, deleted = request_json(f"{self.base}/api/sessions/{sid}?profile=default", method="DELETE")
            self.assertEqual(st_del, 200)
            self.assertTrue(deleted["ok"])
            st_gone, _ = request_json(f"{self.base}/api/sessions/{sid}?profile=default")
            self.assertEqual(st_gone, 404)
        finally:
            sock.close()

        # 7) Assert zero requests reached the 8642 trap port.
        status_trap, trap = request_json(f"{self.base}/api/mock/trap-requests", token=None)
        self.assertEqual(status_trap, 200)
        self.assertEqual(trap["count"], 0, trap)

    def test_backend_only_probe_connect_list_sessions_and_probe_error_paths(self):
        # 1) Backend-first probe (no API key): /api/status -> WS profiles.list -> GET /api/sessions
        st_status, status = request_json(f"{self.base}/api/status", token=None)
        self.assertEqual(st_status, 200)
        self.assertIn("version", status)
        self.assertFalse(status.get("auth_required", False))

        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            profiles = rpc_ok(sock, "p3b2-p1", "profiles.list", {"include_sessions": False})
            self.assertIn("profiles", profiles)
            self.assertGreaterEqual(len(profiles["profiles"]), 1)
        finally:
            sock.close()

        st_list, listed = request_json(f"{self.base}/api/sessions?order=recent&limit=20&offset=0&profile=default")
        self.assertEqual(st_list, 200)
        self.assertGreaterEqual(len(listed.get("sessions", [])), 1)

        # 2) Sign-in required fault (401) vs outdated backend fault (404 unrouted)
        request_json(f"{self.base}/api/mock/faults", method="POST", body={"unauth": True}, token=None)
        st_unauth, _ = request_json(f"{self.base}/api/sessions?order=recent&limit=20&offset=0&profile=default")
        self.assertEqual(st_unauth, 401)

        request_json(
            f"{self.base}/api/mock/faults",
            method="POST",
            body={"unauth": False, "unrouted": ["/api/sessions"]},
            token=None,
        )
        st_old, old_body = request_json(f"{self.base}/api/sessions?order=recent&limit=20&offset=0&profile=default")
        self.assertEqual(st_old, 404)
        self.assertIn("No such API endpoint", old_body.get("detail", ""))

        # 3) Zero traffic ever hit the 8642 trap port.
        status_trap, trap = request_json(f"{self.base}/api/mock/trap-requests", token=None)
        self.assertEqual(status_trap, 200)
        self.assertEqual(trap["count"], 0, trap)

    def test_p5b_normal_chat_quick_reply_and_gateway_pid_without_8642(self):
        # 1) /api/status returns gateway_pid on ungated backend without hitting 8642.
        st_status, status = request_json(f"{self.base}/api/status", token=None)
        self.assertEqual(st_status, 200)
        self.assertFalse(status.get("auth_required", False))
        self.assertIsInstance(status.get("gateway_pid"), int)
        self.assertGreater(status["gateway_pid"], 0)

        # 2) Normal chat quick reply (no profile): WS session.resume(omit_messages=True) -> prompt.submit.
        st_list, listed = request_json(f"{self.base}/api/sessions?order=recent&limit=20&offset=0&profile=default")
        self.assertEqual(st_list, 200)
        normal = next((row for row in listed.get("sessions", []) if row.get("title") != "Bot Chat"), None)
        self.assertIsNotNone(normal, listed)
        sid = normal["id"]

        sock = Socket(self.port, f"/api/ws?token={TOKEN}")
        try:
            ready = sock.recv()
            self.assertEqual(ready["params"]["type"], "gateway.ready")

            resumed = rpc_ok(sock, "p5b-resume", "session.resume", {"session_id": sid, "omit_messages": True})
            runtime = resumed.get("session_id")
            self.assertTrue(runtime)
            self.assertEqual(resumed.get("messages"), [])
            self.assertTrue(resumed.get("messages_omitted"))

            submitted = rpc_ok(
                sock, "p5b-submit", "prompt.submit", {"session_id": runtime, "text": "Quick reply from push"}
            )
            self.assertEqual(submitted.get("status"), "streaming")

            deadline = time.monotonic() + 10
            saw_complete = False
            while time.monotonic() < deadline:
                frame = sock.recv()
                self.assertIsNotNone(frame)
                ev_type = frame.get("params", {}).get("type")
                if ev_type == "message.complete":
                    saw_complete = True
                if ev_type == "session.info" and frame.get("params", {}).get("payload", {}).get("running") is False:
                    break
            self.assertTrue(saw_complete, "expected message.complete after prompt.submit")
        finally:
            sock.close()

        # 3) Zero traffic reached the 8642 trap port.
        status_trap, trap = request_json(f"{self.base}/api/mock/trap-requests", token=None)
        self.assertEqual(status_trap, 200)
        self.assertEqual(trap["count"], 0, trap)


if __name__ == "__main__":
    unittest.main()
