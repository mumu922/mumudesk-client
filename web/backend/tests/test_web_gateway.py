"""Regression tests for the optional Web Gateway compatibility layer."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

BACKEND_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND_DIR))

from mumudesk.web_gateway import (  # noqa: E402
    WebGatewayRegistry,
    WebGatewayUnavailable,
    _bound_port,
)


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

    def test_ticket_issuance_fails_closed_when_gateway_is_disabled_or_not_started(self):
        row = {"relay": False}
        disabled = WebGatewayRegistry(SimpleNamespace(web_gateway_enabled=False))
        with self.assertRaisesRegex(WebGatewayUnavailable, "未配置或未启用"):
            disabled.authorize(1, "123456", "auto", row)

        unavailable = WebGatewayRegistry(SimpleNamespace(web_gateway_enabled=True))
        with self.assertRaisesRegex(WebGatewayUnavailable, "未配置或未启动"):
            unavailable.authorize(1, "123456", "auto", row)
        with self.assertRaisesRegex(WebGatewayUnavailable, "未配置或未启动"):
            unavailable.create_session(1, "123456", "uuid", row)

    def test_unknown_websocket_session_is_closed_without_server_handler_error(self):
        class Connection:
            def __init__(self):
                self.sent = []
                self.closed = False

            def send(self, value):
                self.sent.append(value)

            def close(self, **_kwargs):
                self.closed = True

        connection = Connection()
        registry = WebGatewayRegistry(SimpleNamespace())
        registry._handle_socket(connection, "missing", "signal")
        self.assertTrue(connection.closed)
        self.assertIn("error", connection.sent[0])


if __name__ == "__main__":
    unittest.main()
