"""Regression tests for the real HTTP application entry point."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND_DIR))

from app import create_server  # noqa: E402
from mumudesk import db  # noqa: E402
from mumudesk.config import Config  # noqa: E402


class AppStartupTests(unittest.TestCase):
    def test_server_exposes_api_for_gateway_lifecycle(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            cfg = Config(host="127.0.0.1", port=0, db_path=os.path.join(tmpdir, "app.db"))
            db.init_db(cfg.db_path)
            server = create_server(cfg)
            try:
                self.assertIs(server.api, server.RequestHandlerClass.api)
                self.assertIs(server.api.web_gateway.cfg, cfg)
            finally:
                server.server_close()


if __name__ == "__main__":
    unittest.main()
