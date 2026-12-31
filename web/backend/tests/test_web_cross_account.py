"""Regression tests for cross-account Web remote sessions."""

from __future__ import annotations

import base64
import json
import os
import sys
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import patch

BACKEND_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND_DIR))

from mumudesk import db, security  # noqa: E402
from mumudesk.api import Api, Request  # noqa: E402
from mumudesk.config import Config  # noqa: E402
from mumudesk.web_gateway import (  # noqa: E402
    DeviceDirectory,
    WebGatewayError,
    WebGatewayUnavailable,
)


class CrossAccountWebRemoteTest(unittest.TestCase):
    device_id = "123456"
    device_uuid = "uuid-owner-a"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.cfg = Config(
            db_path=os.path.join(self.tmp.name, "test.db"),
            web_gateway_enabled=True,
            online_window=60,
            official_relays=("8.8.8.8:21118",),
        )
        db.init_db(self.cfg.db_path)
        self.api = Api(self.cfg)
        self.api.web_gateway._server = object()
        self.users = {name: self._user(name) for name in ("owner-a", "controller-b")}
        self._directory(self.device_uuid)
        self._device(self.users["owner-a"][0], self.device_uuid)

    def tearDown(self):
        self.tmp.cleanup()

    def _user(self, name: str) -> tuple[int, str]:
        now = db.now_ts()
        token = f"test-token-{name}"
        with closing(db.connect(self.cfg.db_path)) as conn:
            cursor = conn.execute(
                "INSERT INTO users(username, email, password_hash, created_at, updated_at)"
                " VALUES(?,?,?,?,?)",
                (name, f"{name}@example.com", "unused", now, now),
            )
            user_id = int(cursor.lastrowid)
            conn.execute(
                "INSERT INTO sessions(token_hash, user_id, created_at, expires_at, last_used_at, info)"
                " VALUES(?,?,?,?,?,?)",
                (security.token_hash(token), user_id, now, now + 3600, now, "test"),
            )
            conn.commit()
        return user_id, token

    def _sql(self, statement: str, params=()) -> None:
        with closing(db.connect(self.cfg.db_path)) as conn:
            conn.execute(statement, params)
            conn.commit()

    def _device(self, user_id: int, device_uuid: str, *, policy="active",
                last_seen=None, device_id=None) -> None:
        now = db.now_ts()
        device_id = device_id or self.device_id
        self._sql(
            "INSERT INTO devices(user_id, id, uuid, device_ref, policy, last_seen, created_at, updated_at)"
            " VALUES(?,?,?,?,?,?,?,?)",
            (user_id, device_id, device_uuid, f"ref-{user_id}-{device_id}", policy,
             now if last_seen is None else last_seen, now, now),
        )

    def _directory(self, device_uuid: str, *, device_id=None) -> None:
        entry = {
            "id": device_id or self.device_id,
            "uuid": device_uuid,
            "peer_addr": "8.8.8.8:21118",
            "signed_id_pk": "trusted-directory-signature",
            "relay": True,
        }
        self.api.web_gateway.directory.load = lambda: (7, {entry["id"]: dict(entry)})

    def _call(self, method: str, path: str, body: dict | None, account: str):
        request = Request(
            method=method,
            path=path,
            headers={"authorization": f"Bearer {self.users[account][1]}"},
            body=json.dumps(body or {}).encode("utf-8"),
            client_ip="127.0.0.1",
        )
        response = self.api.dispatch(request)
        return response.status, json.loads(response.body.decode("utf-8"))

    def _session(self):
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "controller-b")[0], 200)
        status, session = self._call("POST", "/api/web/sessions",
                                     {"peer_id": self.device_id}, "controller-b")
        self.assertEqual(status, 201, session)
        return session

    def test_cross_account_session_invitation_and_controller_isolation(self):
        session = self._session()
        stored = self.api.web_gateway._sessions[session["session_id"]]
        self.assertEqual(stored.owner_user_id, self.users["owner-a"][0])
        self.assertEqual(stored.device_uuid, self.device_uuid)
        self.assertEqual(stored.peer_addr, "8.8.8.8:21118")
        self.assertEqual(stored.signed_id_pk, "trusted-directory-signature")

        heartbeat = {"id": self.device_id, "uuid": self.device_uuid}
        self.assertNotIn("web_invitation", self._call("POST", "/api/heartbeat", heartbeat,
                                                       "controller-b")[1])
        status, owner_reply = self._call("POST", "/api/heartbeat", heartbeat, "owner-a")
        self.assertEqual(status, 200)
        self.assertEqual(owner_reply["web_invitation"]["session_id"], session["session_id"])
        self.assertNotIn("web_invitation", self._call("POST", "/api/heartbeat", heartbeat,
                                                       "owner-a")[1])

        relay_path = f"/api/web/sessions/{session['session_id']}/relay"
        self.assertEqual(self._call("POST", relay_path, {}, "owner-a")[0], 403)
        self.assertEqual(self._call("POST", relay_path, {}, "controller-b")[0], 200)
        delete_path = f"/api/web/sessions/{session['session_id']}"
        self.assertEqual(self._call("DELETE", delete_path, {}, "owner-a")[0], 403)
        self.assertEqual(self._call("DELETE", delete_path, {}, "controller-b")[0], 200)

        self._directory("uuid-owner-a-self", device_id="654321")
        self._device(self.users["owner-a"][0], "uuid-owner-a-self", device_id="654321")
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": "654321"}, "owner-a")[0], 200)
        self.assertEqual(self._call("POST", "/api/web/sessions",
                                    {"peer_id": "654321"}, "owner-a")[0], 201)

    def test_latest_policy_and_device_guards_are_enforced(self):
        now = db.now_ts()
        self._sql("UPDATE devices SET last_seen = ? WHERE user_id = ? AND id = ?",
                  (now - self.cfg.online_window - 1, self.users["owner-a"][0], self.device_id))
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "controller-b")[0], 409)
        self._sql("UPDATE devices SET policy = ?, last_seen = ? WHERE user_id = ? AND id = ?",
                  ("frozen", now, self.users["owner-a"][0], self.device_id))
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "controller-b")[0], 403)
        self._sql("UPDATE devices SET policy = ? WHERE user_id = ? AND id = ?",
                  ("banned", self.users["owner-a"][0], self.device_id))
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "controller-b")[0], 403)

        self._directory(self.device_uuid, device_id="654321")
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "controller-b")[0], 503)
        self._directory("uuid-from-directory")
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "controller-b")[0], 409)

        self._directory(self.device_uuid)
        self._sql("UPDATE devices SET policy = ?, last_seen = ? WHERE user_id = ? AND id = ?",
                  ("active", now - 10, self.users["owner-a"][0], self.device_id))
        self._device(self.users["controller-b"][0], self.device_uuid, policy="frozen",
                     last_seen=now)
        self.assertEqual(self._call("POST", "/api/relay/authorize",
                                    {"peer_id": self.device_id}, "owner-a")[0], 403)

    def test_directory_requires_root_and_propagates_signature_failure(self):
        path = Path(self.tmp.name, "directory.json")
        path.write_text(json.dumps({"revision": 1, "devices": [{
            "id": self.device_id,
            "uuid": self.device_uuid,
            "peer_addr": "8.8.8.8:21118",
            "signed_id_pk": "not-a-signature",
        }]}), encoding="utf-8")
        cfg = Config(web_device_directory=str(path))
        with self.assertRaisesRegex(WebGatewayUnavailable, "未配置 ID 服务器签名公钥"):
            DeviceDirectory(cfg).load()

        root = base64.b64encode(b"r" * 32).decode("ascii")
        cfg.id_server_public_key = root
        with patch("mumudesk.web_gateway._verify_signed_id",
                   side_effect=WebGatewayError("签名校验失败")) as verify:
            with self.assertRaisesRegex(WebGatewayError, "签名校验失败"):
                DeviceDirectory(cfg).load()
        verify.assert_called_once_with("not-a-signature", self.device_id, root)


if __name__ == "__main__":
    unittest.main()
