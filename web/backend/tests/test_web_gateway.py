"""Regression tests for the optional Web Gateway compatibility layer."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

BACKEND_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND_DIR))

from mumudesk.web_gateway import WebGatewayRegistry, _bound_port  # noqa: E402


class WebGatewayCompatibilityTest(unittest.TestCase):
    def test_bound_port_accepts_single_socket_and_legacy_socket_list(self):
        socket = SimpleNamespace(getsockname=lambda: ("127.0.0.1", 38123))
        self.assertEqual(_bound_port(socket, 0), 38123)
        self.assertEqual(_bound_port([socket], 0), 38123)
        self.assertEqual(_bound_port(None, 0), 0)

    def test_websocket_handler_accepts_websockets_v17_request_path(self):
        registry = WebGatewayRegistry(SimpleNamespace())
        calls = []
        registry._handle_socket = lambda connection, session_id, channel: calls.append(
            (session_id, channel)
        )
        connection = SimpleNamespace(
            path="",
            request=SimpleNamespace(path="/api/web/sessions/session_1/signal?ticket=ignored"),
        )
        registry.websocket_handler(connection)
        self.assertEqual(calls, [("session_1", "signal")])


if __name__ == "__main__":
    unittest.main()
