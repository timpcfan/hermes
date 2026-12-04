"""Mock coverage for Auto-name (`llm.oneshot`, `task: "title_generation"`, `auxiliary.title_generation.language`).

    python3 -I -m unittest discover -s Tools/mock-hermes/tests -p test_auto_title.py
"""

import unittest

from test_audio import Socket
from test_sending import MockCase, TOKEN


class AutoTitleMockTests(MockCase):
    def open_socket(self):
        ws = Socket(self.port, f"/api/ws?token={TOKEN}")
        self.addCleanup(ws.close)
        ws.sock.settimeout(20)
        self.next_id = 0
        self.events = []
        return ws

    def setUp(self):
        self.call("POST", "/api/mock/inspector/oneshot", {"reset": True, "language": "Chinese", "profile": "default"})

    def test_seeded_english_chat_messages_and_config_language(self):
        status, body = self.call(
            "GET",
            "/api/sessions/20261013_152000_title01/messages?limit=60&offset=0&order=latest&include_compacted=true&profile=default",
        )
        self.assertEqual(status, 200)
        roles = [m["role"] for m in body["messages"]]
        self.assertIn("user", roles)
        self.assertIn("tool", roles)
        self.assertIn("assistant", roles)
        self.assertIn("Safari drops our WebSocket", body["messages"][0]["content"])

        status, oldest = self.call(
            "GET",
            "/api/sessions/20261013_152000_title01/messages?limit=1&offset=0&order=oldest&include_compacted=true&profile=default",
        )
        self.assertEqual(status, 200)
        self.assertEqual(len(oldest["messages"]), 1)
        self.assertIn("Safari drops our WebSocket", oldest["messages"][0]["content"])

        status, cfg = self.call("GET", "/api/config?profile=default")
        self.assertEqual(status, 200)
        self.assertEqual(cfg["auxiliary"]["title_generation"]["language"], "Chinese")

    def test_oneshot_title_generation_language_and_errors(self):
        ws = self.open_socket()
        excerpt = (
            "User: Hey, can we debug why Safari drops our WebSocket connection on port 19119 after 30 seconds?\n"
            "Assistant: Added the 15-second heartbeat ping in GatewaySocket.swift and confirmed reconnects stay alive."
        )

        # Chinese pinned from English opening
        zh_res = self.rpc(
            ws,
            "llm.oneshot",
            {
                "task": "title_generation",
                "profile": "default",
                "instructions": "Write a short title.\n- Write the title in Chinese.",
                "input": excerpt,
                "temperature": 0.2,
                "max_tokens": 256,
            },
        )
        self.assertEqual(zh_res["result"]["text"], "修复 GatewaySocket.swift 心跳断连")

        # Match user language (English)
        en_res = self.rpc(
            ws,
            "llm.oneshot",
            {
                "task": "title_generation",
                "profile": "default",
                "instructions": "Write a short title.\n- Write the title in the same language as the user's messages.",
                "input": excerpt,
            },
        )
        self.assertEqual(en_res["result"]["text"], "Fix GatewaySocket.swift WebSocket heartbeat")

        # Empty input/instructions -> 4030
        bad = self.rpc(ws, "llm.oneshot", {"task": "title_generation"})
        self.assertEqual(bad["error"]["code"], 4030)

        # Simulated failure -> 5030
        self.call("POST", "/api/mock/inspector/oneshot", {"fail": "upstream timeout"})
        failed = self.rpc(ws, "llm.oneshot", {"task": "title_generation", "instructions": "name it", "input": excerpt})
        self.assertEqual(failed["error"]["code"], 5030)

        # Simulated empty response -> {"text": ""}
        self.call("POST", "/api/mock/inspector/oneshot", {"fail": False, "empty": True})
        empty = self.rpc(ws, "llm.oneshot", {"task": "title_generation", "instructions": "name it", "input": excerpt})
        self.assertEqual(empty["result"]["text"], "")

        # Call counter recorded all 5 requests
        status, stats = self.call("GET", "/api/mock/inspector/oneshot")
        self.assertEqual(status, 200)
        self.assertEqual(stats["count"], 5)


if __name__ == "__main__":
    unittest.main()
