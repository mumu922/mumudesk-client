"""End-to-end tests for the MuMuDesk console backend (stdlib unittest only).

Run:
    cd web/backend
    python -m unittest discover -s tests -v
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import secrets
import sqlite3
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from contextlib import closing
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from unittest.mock import patch

BACKEND_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND_DIR))

from app import bootstrap, create_server  # noqa: E402
from mumudesk import db, mailer, security, turnstile  # noqa: E402
from mumudesk.api import Api, Request  # noqa: E402
from mumudesk.config import Config  # noqa: E402
from migrate import run_migration  # noqa: E402


class ServerHarness:
    def __init__(self, tmpdir: str, *, frontend_dir: str | None = None, remote_dir: str | None = None):
        self.cfg = Config()
        self.cfg.host = "127.0.0.1"
        self.cfg.port = 0
        self.cfg.db_path = os.path.join(tmpdir, "test.db")
        if frontend_dir:
            self.cfg.frontend_dir = frontend_dir
        if remote_dir:
            self.cfg.remote_dir = remote_dir
        self.cfg.dev_mode = True
        self.cfg.email_code_cooldown = 0
        self.cfg.bootstrap_admin_email = "admin@mumudesk.test"
        self.cfg.bootstrap_admin_password = "admin-password"
        db.init_db(self.cfg.db_path)
        bootstrap(self.cfg)
        self.httpd = create_server(self.cfg)
        self.port = self.httpd.server_address[1]
        self.base = f"http://127.0.0.1:{self.port}"
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    def call(self, method: str, path: str, body=None, token: str | None = None, *, if_match=None):
        status, _, parsed, text = self.call_raw(method, path, body, token, if_match=if_match)
        return status, parsed, text

    def call_raw(self, method: str, path: str, body=None, token: str | None = None, *, if_match=None):
        url = self.base + path
        data = None
        headers = {}
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json"
        if token:
            headers["Authorization"] = f"Bearer {token}"
        if if_match is not None:
            headers["If-Match"] = if_match
        req = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                raw = resp.read()
                status = resp.status
                ctype = resp.headers.get("Content-Type", "")
                response_headers = dict(resp.headers.items())
        except urllib.error.HTTPError as err:
            raw = err.read()
            status = err.code
            ctype = err.headers.get("Content-Type", "")
            response_headers = dict(err.headers.items())
        text = raw.decode("utf-8", "replace")
        parsed = None
        if "application/json" in ctype:
            try:
                parsed = json.loads(text)
            except ValueError:
                parsed = None
        return status, response_headers, parsed, text


class ApiFlowTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        frontend = os.path.join(cls.tmp.name, "frontend")
        os.makedirs(os.path.join(frontend, "assets"), exist_ok=True)
        Path(frontend, "index.html").write_text("<!doctype html><title>MuMuDesk</title>", encoding="utf-8")
        Path(frontend, "assets", "icon.svg").write_text("<svg xmlns='http://www.w3.org/2000/svg'/>", encoding="utf-8")
        remote = os.path.join(cls.tmp.name, "remote")
        os.makedirs(os.path.join(remote, "src"), exist_ok=True)
        Path(remote, "index.html").write_text("<!doctype html><title>MuMuDesk Web Remote</title>", encoding="utf-8")
        Path(remote, "src", "page.js").write_text("export const remotePage = true;", encoding="utf-8")
        cls.frontend = frontend
        cls.remote = remote
        cls.srv = ServerHarness(cls.tmp.name, frontend_dir=frontend, remote_dir=remote)

    @classmethod
    def tearDownClass(cls):
        cls.srv.close()
        cls.tmp.cleanup()

    def login_admin(self) -> str:
        status, data, _ = self.srv.call(
            "POST", "/api/login",
            {"username": "admin@mumudesk.test", "password": "admin-password", "type": "account", "autoLogin": True},
        )
        self.assertEqual(status, 200, data)
        self.assertEqual(data["type"], "access_token")
        self.assertTrue(data["access_token"])
        self.assertTrue(data["user"]["is_admin"])
        return data["access_token"]

    def test_01_public_endpoints(self):
        status, data, _ = self.srv.call("GET", "/api/health")
        self.assertEqual(status, 200)
        self.assertTrue(data["ok"])
        status, data, _ = self.srv.call("GET", "/api/config")
        self.assertEqual(status, 200)
        self.assertEqual(data["register_domains"], ["gmail.com", "qq.com"])
        self.assertTrue(data["dev_mode"])
        status, data, _ = self.srv.call("POST", "/api/login-options", {})
        self.assertEqual(status, 200)
        self.assertEqual(data, [])
        status, data, _ = self.srv.call("GET", "/api/does-not-exist")
        self.assertEqual(status, 404)

    def test_02_full_register_login_ab_admin_flow(self):
        admin_token = self.login_admin()

        # admin creates invite code owned by admin (shows up as "我的邀请码")
        status, data, _ = self.srv.call(
            "POST", "/api/admin/invite_codes",
            {"note": "测试邀请码", "max_uses": 1, "owner_user_id": 1},
            token=admin_token,
        )
        self.assertEqual(status, 201, data)
        invite_code = data["codes"][0]["code"]
        self.assertRegex(invite_code, r"^MUMU-[A-Z2-9]{4}-[A-Z2-9]{4}$")

        # wrong email domain is rejected
        status, data, _ = self.srv.call("POST", "/api/register/send_code", {"email": "bob@outlook.com"})
        self.assertEqual(status, 400)
        self.assertIn("gmail.com", data["error"])

        # send verification code (dev mode returns dev_code)
        status, data, _ = self.srv.call("POST", "/api/register/send_code", {"email": "alice@gmail.com"})
        self.assertEqual(status, 200, data)
        code = data["dev_code"]
        self.assertRegex(code, r"^\d{6}$")

        # wrong code -> 400 and attempts counted
        status, data, _ = self.srv.call(
            "POST", "/api/register",
            {"email": "alice@gmail.com", "code": "000000" if code != "000000" else "111111",
             "password": "AlicePass123", "invite_code": invite_code},
        )
        self.assertEqual(status, 400)
        self.assertIn("验证码不正确", data["error"])

        # correct registration
        status, data, _ = self.srv.call(
            "POST", "/api/register",
            {"email": "alice@gmail.com", "code": code, "password": "AlicePass123", "invite_code": invite_code},
        )
        self.assertEqual(status, 201, data)
        self.assertEqual(data["user"]["email"], "alice@gmail.com")
        self.assertEqual(data["user"]["name"], "alice")
        alice_id = data["user"]["id"]
        self.assertEqual(data["user"]["status"], 1)

        # invite code is now exhausted
        status, data, _ = self.srv.call("POST", "/api/register/send_code", {"email": "carol@qq.com"})
        self.assertEqual(status, 200, data)
        code2 = data["dev_code"]
        status, data, _ = self.srv.call(
            "POST", "/api/register",
            {"email": "carol@qq.com", "code": code2, "password": "CarolPass123", "invite_code": invite_code},
        )
        self.assertEqual(status, 400)
        self.assertIn("邀请码", data["error"])

        # duplicate email
        status, data, _ = self.srv.call("POST", "/api/register/send_code", {"email": "alice@gmail.com"})
        self.assertEqual(status, 409)

        # login with email and with auto-derived username
        status, data, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice@gmail.com", "password": "AlicePass123", "type": "account"}
        )
        self.assertEqual(status, 200, data)
        alice_token = data["access_token"]
        self.assertFalse(data["user"]["is_admin"])
        status, data, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice", "password": "AlicePass123", "type": "account"}
        )
        self.assertEqual(status, 200, data)

        # wrong password
        status, data, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice@gmail.com", "password": "nope", "type": "account"}
        )
        self.assertEqual(status, 401)
        self.assertEqual(data["error"], "Wrong username or password")

        # currentUser (client-compatible payload)
        status, data, _ = self.srv.call(
            "POST", "/api/currentUser", {"id": "", "uuid": ""}, token=alice_token
        )
        self.assertEqual(status, 200)
        self.assertEqual(data["name"], "alice")
        self.assertEqual(data["email"], "alice@gmail.com")
        self.assertIn("display_name", data)
        status, data, _ = self.srv.call("POST", "/api/currentUser", {"id": "", "uuid": ""})
        self.assertEqual(status, 401)
        self.assertEqual(data["error"], "Invalid token")

        # address book: empty returns literal null
        status, data, text = self.srv.call("POST", "/api/ab/get", {}, token=alice_token)
        self.assertEqual(status, 200)
        self.assertEqual(text.strip(), "null")

        ab = {
            "tags": ["办公室"],
            "peers": [{"id": "123456789", "alias": "公司电脑", "tags": ["办公室"],
                       "password": "sample", "hash": "sample", "hostname": "private"}],
            "tag_colors": "{\"办公室\": 123}",
        }
        status, data, _ = self.srv.call("POST", "/api/ab", {"data": json.dumps(ab)}, token=alice_token)
        self.assertEqual(status, 200)
        self.assertTrue(data.get("ok"))
        status, data, _ = self.srv.call("POST", "/api/ab/get", {}, token=alice_token)
        self.assertEqual(status, 200)
        fetched = json.loads(data["data"])
        expected = {"peers": [{"id": "123456789", "alias": "公司电脑"}], "tags": [], "tag_colors": "{}"}
        self.assertEqual(fetched, expected)
        with closing(sqlite3.connect(self.srv.cfg.db_path)) as conn:
            stored = conn.execute("SELECT data FROM address_books WHERE user_id = ?", (alice_id,)).fetchone()
        self.assertEqual(json.loads(stored[0]), expected)
        self.assertEqual(data["licensed_devices"], 0)

        # device reporting (GUI reporter)
        status, data, text = self.srv.call(
            "POST", "/api/sysinfo",
            {"id": "111222333", "uuid": "dXVpZA==", "hostname": "DESKTOP-ALICE",
             "os": "Windows", "version": "1.0.0", "cpu": "x64", "memory": 16},
            token=alice_token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(text.strip(), "SYSINFO_UPDATED")
        status, data, _ = self.srv.call(
            "POST", "/api/heartbeat",
            {"id": "111222333", "uuid": "dXVpZA==", "ver": 1000000000, "modified_at": 0},
            token=alice_token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(data, {})

        status, data, _ = self.srv.call("GET", "/api/console/devices", token=alice_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["devices"]), 1)
        dev = data["devices"][0]
        self.assertEqual(dev["hostname"], "DESKTOP-ALICE")
        self.assertTrue(dev["online"])
        self.assertIsNotNone(dev["last_seen"])

        # account profile
        status, data, _ = self.srv.call(
            "POST", "/api/account/profile",
            {"display_name": "爱丽丝", "avatar": "https://example.com/a.png"},
            token=alice_token,
        )
        self.assertEqual(status, 200, data)
        self.assertEqual(data["user"]["display_name"], "爱丽丝")
        status, data, _ = self.srv.call(
            "POST", "/api/account/profile", {"avatar": "javascript:alert(1)"}, token=alice_token
        )
        self.assertEqual(status, 400)

        # invite codes owned by admin are listed on the account page
        status, data, _ = self.srv.call("GET", "/api/account/invite_codes", token=admin_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["codes"]), 1)
        self.assertEqual(data["codes"][0]["used_count"], 1)
        self.assertFalse(data["codes"][0]["available"])
        status, data, _ = self.srv.call("GET", "/api/account/invite_codes", token=alice_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["codes"], [])
        status, data, _ = self.srv.call("GET", "/api/account/invite", token=alice_token)
        self.assertEqual(status, 200)
        self.assertIsNone(data["code"])
        status, reset, _ = self.srv.call(
            "POST", "/api/account/invite/reset", {"request_id": "invite-reset-1"}, token=alice_token
        )
        self.assertEqual(status, 201)
        self.assertTrue(reset["code"])
        status, current, _ = self.srv.call("GET", "/api/account/invite", token=alice_token)
        self.assertEqual(status, 200)
        self.assertEqual(current["code"], reset["code"])

        # password change
        status, data, _ = self.srv.call(
            "POST", "/api/account/password",
            {"old_password": "wrong-old", "new_password": "AlicePass456"},
            token=alice_token,
        )
        self.assertEqual(status, 400)
        status, data, _ = self.srv.call(
            "POST", "/api/account/password",
            {"old_password": "AlicePass123", "new_password": "AlicePass456"},
            token=alice_token,
        )
        self.assertEqual(status, 200)
        status, _, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice@gmail.com", "password": "AlicePass123", "type": "account"}
        )
        self.assertEqual(status, 401)
        status, data, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice@gmail.com", "password": "AlicePass456", "type": "account"}
        )
        self.assertEqual(status, 200)
        alice_token = data["access_token"]

        # non-admin is rejected from admin endpoints
        for method, path in (
            ("GET", "/api/admin/users"),
            ("GET", "/api/admin/devices"),
            ("GET", "/api/admin/invite_codes"),
        ):
            status, data, _ = self.srv.call(method, path, token=alice_token)
            self.assertEqual(status, 403, path)

        # admin views
        status, data, _ = self.srv.call("GET", "/api/admin/users", token=admin_token)
        self.assertEqual(status, 200)
        usernames = {u["username"]: u for u in data["users"]}
        self.assertIn("admin", usernames)
        self.assertIn("alice", usernames)
        self.assertEqual(usernames["alice"]["device_count"], 1)
        self.assertTrue(usernames["alice"]["online"])

        status, data, _ = self.srv.call("GET", "/api/admin/devices", token=admin_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["devices"][0]["username"], "alice")
        self.assertEqual(data["devices"][0]["id"], "111222333")

        status, data, _ = self.srv.call("GET", "/api/admin/invite_codes", token=admin_token)
        self.assertEqual(status, 200)
        admin_codes = [code for code in data["codes"] if code["owner_username"] == "admin"]
        self.assertEqual(len(admin_codes), 1)
        self.assertEqual(admin_codes[0]["used_count"], 1)

        # admin cannot disable self
        status, data, _ = self.srv.call(
            "POST", "/api/admin/users/1/status", {"status": 0}, token=admin_token
        )
        self.assertEqual(status, 400)

        # disable alice -> sessions revoked, login rejected
        status, data, _ = self.srv.call(
            "POST", "/api/admin/users/2/status", {"status": 0}, token=admin_token
        )
        self.assertEqual(status, 200)
        status, data, _ = self.srv.call("POST", "/api/currentUser", {}, token=alice_token)
        self.assertIn(status, (401, 403))
        status, data, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice@gmail.com", "password": "AlicePass456", "type": "account"}
        )
        self.assertEqual(status, 403)
        self.assertIn("disabled", data["error"].lower())
        # re-enable
        status, _, _ = self.srv.call("POST", "/api/admin/users/2/status", {"status": 1}, token=admin_token)
        self.assertEqual(status, 200)

        # admin creates a second invite owned by alice, then alice sees it
        status, data, _ = self.srv.call(
            "POST", "/api/admin/invite_codes",
            {"note": "给 alice", "max_uses": 3, "owner_user_id": 2, "count": 2},
            token=admin_token,
        )
        self.assertEqual(status, 201)
        self.assertEqual(len(data["codes"]), 2)
        status, data, _ = self.srv.call(
            "POST", "/api/login", {"username": "alice@gmail.com", "password": "AlicePass456", "type": "account"}
        )
        alice_token = data["access_token"]
        status, data, _ = self.srv.call("GET", "/api/account/invite_codes", token=alice_token)
        self.assertGreaterEqual(len(data["codes"]), 2)
        self.assertTrue(any(code["available"] for code in data["codes"]))

        # disable + delete invite
        code3 = data["codes"][0]["code"]
        status, data, _ = self.srv.call(
            "POST", f"/api/admin/invite_codes/{code3}/disable", {"disabled": True}, token=admin_token
        )
        self.assertEqual(status, 200)
        status, data, _ = self.srv.call("DELETE", f"/api/admin/invite_codes/{code3}", token=admin_token)
        self.assertEqual(status, 200)

        # admin password reset for a user
        status, data, _ = self.srv.call(
            "POST", "/api/admin/users/2/password", {"password": "ResetPass789"}, token=admin_token
        )
        self.assertEqual(status, 200)
        status, _, _ = self.srv.call("POST", "/api/currentUser", {}, token=alice_token)
        self.assertEqual(status, 401)

        # logout revokes the admin token
        status, data, _ = self.srv.call("POST", "/api/logout", {}, token=admin_token)
        self.assertEqual(status, 200)
        status, _, _ = self.srv.call("POST", "/api/currentUser", {}, token=admin_token)
        self.assertEqual(status, 401)

    def test_03_register_attempt_limit_and_cooldown(self):
        admin_token = self.login_admin()
        status, data, _ = self.srv.call(
            "POST", "/api/admin/invite_codes", {"note": "limit", "max_uses": 5}, token=admin_token
        )
        invite = data["codes"][0]["code"]
        status, data, _ = self.srv.call("POST", "/api/register/send_code", {"email": "dave@qq.com"})
        self.assertEqual(status, 200)
        code = data["dev_code"]
        wrong = "000000" if code != "000000" else "111111"
        for _ in range(5):
            status, data, _ = self.srv.call(
                "POST", "/api/register",
                {"email": "dave@qq.com", "code": wrong, "password": "DavePass123", "invite_code": invite},
            )
            self.assertEqual(status, 400)
            self.assertIn("验证码不正确", data["error"])
        status, data, _ = self.srv.call(
            "POST", "/api/register",
            {"email": "dave@qq.com", "code": code, "password": "DavePass123", "invite_code": invite},
        )
        self.assertEqual(status, 400)
        self.assertIn("次数过多", data["error"])

    def test_04_static_and_security_headers(self):
        status, _, text = self.srv.call("GET", "/")
        self.assertEqual(status, 200)
        self.assertIn("MuMuDesk", text)
        status, _, text = self.srv.call("GET", "/register")
        self.assertEqual(status, 200)
        self.assertIn("MuMuDesk", text)
        status, _, _ = self.srv.call("GET", "/assets/icon.svg")
        self.assertEqual(status, 200)
        status, _, text = self.srv.call("GET", "/remote/")
        self.assertEqual(status, 200)
        self.assertIn("Web Remote", text)
        status, headers, _, text = self.srv.call_raw("GET", "/remote/src/page.js")
        self.assertEqual(status, 200)
        self.assertIn("remotePage", text)
        self.assertEqual(headers.get("Cache-Control"), "no-cache")
        status, _, _ = self.srv.call("GET", "/../backend/app.py")
        self.assertEqual(status, 404)
        status, _, _ = self.srv.call("POST", "/api/register")
        self.assertEqual(status, 400)

        # A missing remote bundle must be visible as a deployment failure.
        # It must not silently serve the account-console SPA as /remote/.
        original_remote_dir = self.srv.cfg.remote_dir
        try:
            self.srv.cfg.remote_dir = os.path.join(self.tmp.name, "remote-not-deployed")
            status, _, text = self.srv.call("GET", "/remote/")
            self.assertEqual(status, 503)
            self.assertIn("not deployed", text)
            status, _, _ = self.srv.call("GET", "/remote/src/page.js")
            self.assertEqual(status, 404)
        finally:
            self.srv.cfg.remote_dir = original_remote_dir

    def test_05_admin_create_user(self):
        path = "/api/admin/users"
        admin = self.login_admin()
        password = secrets.token_urlsafe(16)
        body = {"email": "  NewMember@QQ.COM ", "password": password}
        self.assertEqual(self.srv.call("POST", path, body)[0], 401)
        status, data, text = self.srv.call("POST", path, body, admin)
        self.assertEqual(status, 201, data)
        self.assertEqual(data["user"]["email"], "newmember@qq.com")
        self.assertFalse(data["user"]["is_admin"])
        self.assertNotIn(password, text)
        self.assertNotIn("password_hash", data["user"])

        status, login, _ = self.srv.call("POST", "/api/login", {
            "username": "newmember@qq.com", "password": password,
        })
        self.assertEqual(status, 200, login)
        body.update(email="newmember@gmail.com", is_admin=True)
        self.assertEqual(self.srv.call("POST", path, body, login["access_token"])[0], 403)
        status, created, _ = self.srv.call("POST", path, body, admin)
        self.assertEqual(status, 201, created)
        self.assertTrue(created["user"]["is_admin"])
        self.assertNotEqual(created["user"]["username"], data["user"]["username"])
        body.update(email="NEWMEMBER@qq.com")
        self.assertEqual(self.srv.call("POST", path, body, admin)[0], 409)
        _, listing, _ = self.srv.call("GET", path, token=admin)
        roles = {u["email"]: u["is_admin"] for u in listing["users"]}
        self.assertFalse(roles["newmember@qq.com"])
        self.assertTrue(roles["newmember@gmail.com"])

    def test_06_admin_create_user_rejects_invalid_fields(self):
        admin = self.login_admin()
        body = {"email": "invalidfields@gmail.com", "password": secrets.token_urlsafe(16)}
        for invalid in ({"email": "bad@"}, {"email": "a@notqq.com"}, {"password": "short"},
                        {"password": "x" * 129}, {"password": 12345678}, {"is_admin": "false"}):
            with self.subTest(field=next(iter(invalid))):
                status, data, _ = self.srv.call("POST", "/api/admin/users", {**body, **invalid}, admin)
                self.assertEqual(status, 400, data)


    def test_07_native_registration_and_web_verification_are_separate(self):
        admin = self.login_admin()
        _, data, _ = self.srv.call("POST", "/api/admin/invite_codes", {"max_uses": 1}, admin)
        invite = data["codes"][0]["code"]
        path = "/api/client/register"
        email = {"email": "native@qq.com"}
        with patch.object(turnstile, "turnstile_required", return_value=True), \
                patch.object(turnstile, "verify_turnstile", return_value=False), \
                patch.object(mailer, "send_register_code") as send:
            self.assertEqual(self.srv.call("POST", "/api/register/send_code", email)[0], 400)
            self.assertEqual(self.srv.call("POST", path + "/send_code", {"email": "x@example.com"})[0], 400)
            self.assertEqual(self.srv.call("POST", path + "/send_code", {**email, "role": "admin"})[0], 400)
            status, payload, _ = self.srv.call("POST", path + "/send_code", email)
            self.assertEqual(status, 200)
            self.assertEqual(payload, {"ok": True, "expires_in": 600})
            self.assertEqual(send.call_count, 1)
            sent_to, code = send.call_args.args[1:]
            self.assertEqual(sent_to, email["email"])
            body = {**email, "code": code, "password": "TestOnlyPass123", "invite_code": invite}
            self.assertEqual(self.srv.call("POST", "/api/register", body)[0], 400)
            self.assertEqual(self.srv.call("POST", path, {**body, "invite_code": "bad"})[0], 400)
            self.assertEqual(self.srv.call("POST", path, {**body, "is_admin": True})[0], 400)
            status, payload, raw = self.srv.call("POST", path, body)
            self.assertEqual(status, 201)
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["user"]["email"], email["email"])
            self.assertFalse(payload["user"]["is_admin"])
            self.assertNotIn(body["password"], raw)
            self.assertEqual(self.srv.call("POST", path, body)[0], 409)

    def test_08_native_mail_errors_and_shared_cooldown(self):
        native = "/api/client/register/send_code"
        with patch.object(mailer, "send_register_code", side_effect=mailer.MailError("failed")):
            self.assertEqual(self.srv.call("POST", native, {"email": "failmail@qq.com"})[0], 503)
        email = {"email": "cooldown@gmail.com"}
        with patch.object(self.srv.cfg, "email_code_cooldown", 60), \
                patch.object(mailer, "send_register_code") as send:
            with ThreadPoolExecutor(max_workers=2) as pool:
                statuses = list(pool.map(lambda url: self.srv.call("POST", url, email)[0],
                                         [native, "/api/register/send_code"]))
            self.assertEqual(sorted(statuses), [200, 429])
            self.assertEqual(send.call_count, 1)

    def test_09_vault_is_per_account_and_deleted_with_legacy_peers(self):
        admin = self.login_admin()
        account = {"email": "vault@gmail.com", "password": "VaultTest12345", "is_admin": False}
        self.assertEqual(self.srv.call("POST", "/api/admin/users", account, admin)[0], 201)
        _, auth, _ = self.srv.call("POST", "/api/login", {
            "username": account["email"], "password": account["password"], "type": "account",
        })
        token = auth["access_token"]
        path = "/api/ab/vault"
        empty = {"revision": None, "vault": None}
        self.assertEqual(self.srv.call("POST", path + "/get", {})[0], 401)
        self.assertEqual(self.srv.call("POST", path, empty)[0], 401)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, token)[1], empty)
        peers = [{"id": "desk01", "alias": "电脑"}, {"id": "desk02"}]
        book = {"data": json.dumps({"peers": peers})}
        self.assertEqual(self.srv.call("POST", "/api/ab", book, token)[0], 200)
        request = urllib.request.Request(self.srv.base + "/api/ab/get", data=b"{}",
                                         headers={"Authorization": f"Bearer {token}"})
        with urllib.request.urlopen(request, timeout=10) as response:
            etag = response.headers["ETag"]
        self.assertTrue(etag)

        def encoded(size):
            return base64.b64encode(secrets.token_bytes(size)).decode("ascii")

        vault = {"version": 1, "salt": encoded(16), "check": encoded(48),
                 "entries": {"desk01": encoded(43), "desk02": encoded(44)}}
        for invalid in ({"password": "raw"}, {"check": "invalid"}, {"version": True},
                        {"entries": {"desk01": "not encrypted"}}):
            body = {"vault": {**vault, **invalid}, "revision": None}
            self.assertEqual(self.srv.call("POST", path, body, token)[0], 400)
        initial = {"revision": None, "vault": vault}
        status, data, _ = self.srv.call("POST", path, initial, token)
        self.assertEqual(status, 200)
        revision = data["revision"]
        self.assertEqual(self.srv.call("POST", path, initial, token)[0], 409)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, token)[1],
                         {"revision": revision, "vault": vault})
        self.assertEqual(self.srv.call("POST", path + "/get", {}, admin)[1], empty)
        self.assertNotIn(vault["entries"]["desk01"], self.srv.call("POST", "/api/ab/get", {}, token)[2])

        changed = {"data": json.dumps({"peers": peers[1:]})}
        self.assertEqual(self.srv.call("POST", "/api/ab", changed, token, if_match=etag)[0], 200)
        self.assertEqual(self.srv.call("POST", "/api/ab", book, token, if_match=etag)[0], 412)
        after = self.srv.call("POST", path + "/get", {}, token)[1]
        self.assertNotEqual(after["revision"], revision)
        self.assertEqual(after["vault"]["entries"], {"desk02": vault["entries"]["desk02"]})
        self.assertEqual(self.srv.call("POST", path, {**empty, "revision": revision}, token)[0], 409)
        self.assertEqual(self.srv.call("POST", path, {**after, "vault": vault}, token)[0], 409)
        self.assertEqual(self.srv.call("POST", path, {**after, "vault": None}, token)[0], 200)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, token)[1], empty)

    def test_10_group_sync_and_legacy_address_book_deletion(self):
        admin = self.login_admin()
        account = {"email": "groups@gmail.com", "password": "GroupsTest12345", "is_admin": False}
        self.assertEqual(self.srv.call("POST", "/api/admin/users", account, admin)[0], 201)
        _, auth, _ = self.srv.call("POST", "/api/login", {
            "username": account["email"], "password": account["password"], "type": "account",
        })
        token = auth["access_token"]
        path = "/api/ab/groups"
        empty = {"revision": 0, "groups": {}}
        self.assertEqual(self.srv.call("POST", path + "/get", {})[0], 401)
        self.assertEqual(self.srv.call("POST", path, empty)[0], 401)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, token)[1], empty)
        peers = [{"id": "desk01"}, {"id": "desk02"}]
        self.assertEqual(self.srv.call("POST", "/api/ab", {"data": {"peers": peers}}, token)[0], 200)
        for invalid in ({"未分组": []}, {"组" * 33: []}, {"A": [], "a": []}, {" A": []},
                        {"A": [1]}, {"A": ["desk01"], "B": ["desk01"]}):
            self.assertEqual(self.srv.call("POST", path, {**empty, "groups": invalid}, token)[0], 400)
        groups = {"工作": ["desk01"], "家": ["desk02"]}
        initial = {"revision": 0, "groups": groups}
        self.assertEqual(self.srv.call("POST", path, initial, admin)[0], 409)
        with ThreadPoolExecutor(max_workers=2) as pool:
            writes = list(pool.map(lambda _: self.srv.call("POST", path, initial, token), range(2)))
        self.assertEqual(sorted(result[0] for result in writes), [200, 409])
        saved = {"revision": 1, "groups": groups}
        self.assertEqual(next(data for status, data, _ in writes if status == 200), saved)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, admin)[1], empty)
        peers[1]["alias"] = "新备注"
        self.assertEqual(self.srv.call("POST", "/api/ab", {"data": {"peers": peers}}, token)[0], 200)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, token)[1], saved)
        self.assertEqual(self.srv.call("POST", "/api/ab", {"data": {"peers": peers[1:]}}, token)[0], 200)
        self.assertEqual(self.srv.call("POST", path + "/get", {}, token)[1],
                         {"revision": 2, "groups": {"工作": [], "家": ["desk02"]}})
        self.assertEqual(self.srv.call("POST", path, {"revision": 1, "groups": {}}, token)[0], 409)
        self.assertEqual(self.srv.call("POST", path, {"revision": 2, "groups": groups}, token)[0], 409)

    def test_11_deploy_cannot_claim_hbbs_registration(self):
        path = "/api/devices/deploy"
        device = {"id": "Sample01", "uuid": "synthetic", "pk": "synthetic"}
        self.assertEqual(self.srv.call("POST", path, device)[0], 401)
        token = self.login_admin()

        def device_ids():
            status, data, _ = self.srv.call("GET", "/api/console/devices", token=token)
            self.assertEqual(status, 200)
            return {row["id"] for row in data["devices"]}

        before = device_ids()
        self.assertNotIn(device["id"], before)
        self.assertEqual(self.srv.call("POST", path, device, token)[:2],
                         (200, {"result": "NOT_ENABLED"}))
        self.assertEqual(device_ids(), before)

    def test_12_admin_device_actions_keep_hbbs_enforcement_explicit(self):
        admin = self.login_admin()
        device = {
            "id": "AdminDevice01", "uuid": "uuid-admin-01", "hostname": "测试机",
            "os": "Windows", "version": "1.0", "cpu": "x64", "memory": "16GB",
        }
        self.assertEqual(self.srv.call("POST", "/api/sysinfo", device, admin)[0], 200)
        status, data, _ = self.srv.call("GET", "/api/admin/devices", token=admin)
        self.assertEqual(status, 200)
        row = next(item for item in data["devices"] if item["id"] == device["id"])
        self.assertRegex(row["device_ref"], r"^dev-[A-Za-z0-9_]{10,}$")
        self.assertEqual(row["policy"], "active")
        self.assertIsNone(row["hbbs_enforced"])
        self.assertEqual(row["source_ip"], "127.0.0.1")

        action = {
            "revision": row["revision"],
            "reason": "隔离测试冻结", "request_id": "test-freeze-1",
        }
        status, reply, _ = self.srv.call(
            "POST", f"/api/admin/devices/{row['device_ref']}/freeze", action, admin
        )
        self.assertEqual(status, 200)
        self.assertEqual(reply["state"], "applied")
        self.assertFalse(reply["hbbs_enforced"])
        self.assertGreater(reply["revision"], row["revision"])
        legacy_status, _, _ = self.srv.call(
            "POST", f"/api/admin/devices/{row['device_ref']}/actions", action, admin
        )
        self.assertEqual(legacy_status, 404)

        status, data, _ = self.srv.call("GET", "/api/admin/devices", token=admin)
        frozen = next(item for item in data["devices"] if item["device_ref"] == row["device_ref"])
        self.assertEqual(frozen["policy"], "frozen")
        self.assertFalse(frozen["hbbs_enforced"])
        self.assertEqual(frozen["revision"], reply["revision"])

        status, history, _ = self.srv.call(
            "GET", f"/api/admin/devices/{row['device_ref']}/history", token=admin
        )
        self.assertEqual(status, 200)
        self.assertEqual(history["events"][0]["event"], "freeze")
        self.assertEqual(history["events"][0]["source_ip"], "127.0.0.1")

        disconnect = {
            "revision": frozen["revision"],
            "reason": "隔离测试下线", "request_id": "test-disconnect-1",
        }
        status, reply, _ = self.srv.call(
            "POST", f"/api/admin/devices/{row['device_ref']}/force-offline", disconnect, admin
        )
        self.assertEqual(status, 202)
        self.assertIsNone(reply["sessions_ended"])
        status, data, _ = self.srv.call("GET", "/api/admin/devices", token=admin)
        self.assertTrue(next(item for item in data["devices"] if item["device_ref"] == row["device_ref"])["online"])

        queued = {"revision": reply["revision"],
                  "reason": "隔离测试解绑", "request_id": "test-unbind-1"}
        status, queued_reply, _ = self.srv.call(
            "POST", f"/api/admin/devices/{row['device_ref']}/unbind", queued, admin
        )
        self.assertEqual(status, 202)
        self.assertEqual(queued_reply["state"], "queued")

    def test_12b_device_status_is_scoped_and_reports_policy(self):
        admin = self.login_admin()
        active = {"id": "StatusDeviceActive", "uuid": "uuid-status-active"}
        banned = {"id": "StatusDeviceBanned", "uuid": "uuid-status-banned"}
        for device in (active, banned):
            status, data, _ = self.srv.call(
                "POST", "/api/sysinfo",
                {**device, "hostname": "状态测试机", "os": "Windows", "version": "1.1.14-rc4"},
                admin,
            )
            self.assertEqual(status, 200, data)

        status, reply, _ = self.srv.call("POST", "/api/devices/status", active, admin)
        self.assertEqual(status, 200, reply)
        self.assertEqual(reply["device_id"], active["id"])
        self.assertEqual(reply["uuid"], active["uuid"])
        self.assertEqual(reply["status"], "active")
        self.assertFalse(reply["hbbs_enforced"])
        self.assertIsInstance(reply["server_time"], int)

        # UUID is part of the identity.  A stale/replaced UUID is not allowed
        # to inherit the policy of the current device.
        status, _, _ = self.srv.call(
            "POST", "/api/devices/status", {"id": active["id"], "uuid": "wrong-uuid"}, admin
        )
        self.assertEqual(status, 404)
        self.assertEqual(self.srv.call("POST", "/api/devices/status", active)[0], 401)

        row = next(
            item for item in self.srv.call("GET", "/api/admin/devices", token=admin)[1]["devices"]
            if item["id"] == banned["id"]
        )
        status, action, _ = self.srv.call(
            "POST", f"/api/admin/devices/{row['device_ref']}/ban",
            {"revision": row["revision"], "reason": "状态接口回归", "request_id": "status-ban-1"}, admin,
        )
        self.assertEqual(status, 200, action)
        status, reply, _ = self.srv.call("POST", "/api/devices/status", banned, admin)
        self.assertEqual(status, 200, reply)
        self.assertEqual(reply["status"], "banned")

        # Another account cannot probe this account's device status.
        status, created, _ = self.srv.call(
            "POST", "/api/admin/users",
            {"email": "device-status-user@gmail.com", "password": "DeviceStatusPass123"}, admin,
        )
        self.assertEqual(status, 201, created)
        user_token = self.srv.call(
            "POST", "/api/login",
            {"username": "device-status-user@gmail.com", "password": "DeviceStatusPass123", "type": "account"},
        )[1]["access_token"]
        self.assertEqual(self.srv.call("POST", "/api/devices/status", active, user_token)[0], 404)


    def test_13_relay_approval_and_meter_are_scoped_to_one_node(self):
        call = self.srv.call
        admin = self.login_admin()
        credentials = {"email": "relaytester@qq.com", "password": secrets.token_urlsafe(16)}
        self.assertEqual(call("POST", "/api/admin/users", credentials, admin)[0], 201)
        login = {"username": credentials["email"], "password": credentials["password"], "type": "account"}
        owner = call("POST", "/api/login", login)[1]["access_token"]
        path = "/api/console/relays"
        item = {"label": "测试中转", "endpoint": "192.168.64.1:32117"}
        status, node, _ = call("POST", path, item, owner)
        self.assertEqual(status, 201)
        review = f"/api/admin/relays/{node['id']}/status"
        usage = f"/api/relay/nodes/{node['id']}/usage"
        approve = {"status": "approved"}
        self.assertEqual(call("POST", review, approve, owner)[0], 403)
        self.assertEqual(call("POST", usage, {"transferred": 22}, owner)[0], 401)
        self.assertEqual(call("GET", "/api/relay/nodes")[1]["nodes"], [])
        self.assertEqual(call("POST", review, approve, admin)[0], 200)
        self.assertEqual(call("GET", "/api/relay/nodes")[1]["nodes"], [])
        for n, expected in [(22, 200), (22, 200), (21, 409)]:
            self.assertEqual(call("POST", usage, {"transferred": n}, node["report_token"])[0], expected)
        self.assertEqual(call("GET", path, token=owner)[1]["nodes"][0]["transferred"], 22)
        self.assertEqual(call("GET", "/api/relay/nodes")[1]["nodes"], [])
        for reachable in (True, False, True):
            report = {"transferred": 22, "hbbr_reachable": reachable}
            self.assertEqual(call("POST", usage, report, node["report_token"])[0], 200)
            self.assertEqual(call("GET", "/api/relay/nodes")[1]["nodes"],
                             [{"endpoint": item["endpoint"], "shared": True}] if reachable else [])
        self.assertEqual(call("DELETE", f"{path}/{node['id']}", token=admin)[0], 404)
        self.assertEqual(call("DELETE", f"{path}/{node['id']}", token=owner)[0], 200)
        self.assertEqual(call("GET", "/api/relay/nodes")[1]["nodes"], [])
        self.assertEqual(call("POST", usage, {"transferred": 23}, node["report_token"])[0], 401)

    def test_14_connection_history_is_explicit_deduplicated_and_account_scoped(self):
        call, admin = self.srv.call, self.login_admin()
        credentials = {"email": "historytester@qq.com", "password": secrets.token_urlsafe(16)}
        self.assertEqual(call("POST", "/api/admin/users", credentials, admin)[0], 201)
        login = {"username": credentials["email"], "password": credentials["password"]}
        owner = call("POST", "/api/login", login)[1]["access_token"]
        path = "/api/console/connections"
        entry = {"key": "a" * 32, "tail": "8921", "kind": "desktop", "incoming": True,
                 "direct": None, "started": db.now_ts() * 1000, "seconds": 23}
        for _ in range(2):
            self.assertEqual(call("POST", path, {"records": [entry]}, owner)[0], 200)
        for extra in ({"peer": "192.168.1.1"}, {"seconds": None}, {"direct": 1}):
            self.assertEqual(call("POST", path, {"records": [dict(entry, **extra)]}, owner)[0], 400)
        self.assertEqual(call("GET", path, token=admin)[1]["records"], [])
        self.assertEqual(call("GET", path, token=owner)[1]["records"], [entry])
        self.assertEqual(call("DELETE", path, token=owner)[0], 200)
        self.assertEqual(call("GET", path, token=owner)[1]["records"], [])

    def test_relay_usage_keeps_both_directions_and_rejects_counter_reset(self):
        call = self.srv.call
        admin = self.login_admin()
        credentials = {"email": "usage-direction@qq.com", "password": secrets.token_urlsafe(16)}
        self.assertEqual(call("POST", "/api/admin/users", credentials, admin)[0], 201)
        owner = call("POST", "/api/login", {
            "username": credentials["email"], "password": credentials["password"]
        })[1]["access_token"]
        path = "/api/relay/sessions/web-direction-1/usage"
        status, receipt, _ = call("POST", path, {
            "role": "consumer", "seq": 1, "tx_bytes": 100,
            "rx_bytes": 900, "route": "official", "observed_at": db.now_ts(),
        }, owner)
        self.assertEqual(status, 200, receipt)
        self.assertEqual(receipt["upstream_bytes"], 100)
        self.assertEqual(receipt["downstream_bytes"], 900)
        self.assertEqual(receipt["billable_bytes"], 1000)
        self.assertEqual(receipt["settlement"], "pending")
        self.assertEqual(receipt["status"], "recorded_unsettled")
        status, reset, _ = call("POST", path, {
            "role": "consumer", "seq": 2, "tx_bytes": 90,
            "rx_bytes": 950, "route": "official", "observed_at": db.now_ts(),
        }, owner)
        self.assertEqual(status, 200)
        self.assertEqual(reset["status"], "anomaly")
        self.assertEqual(reset["settlement"], "pending")

    def test_contributor_fixture_is_only_available_on_loopback_in_dev_mode(self):
        for cfg in (Config(), Config(dev_mode=True, host="0.0.0.0")):
            self.assertEqual(Api(cfg).dispatch(Request("GET", "/api/contributor/me")).status, 404)

    def test_15_contributor_state_requires_trusted_relay_receipts(self):
        call = self.srv.call
        admin = self.login_admin()
        credentials = {"email": "contributor-local@qq.com", "password": secrets.token_urlsafe(16)}
        self.assertEqual(call("POST", "/api/admin/users", credentials, admin)[0], 201)
        owner = call("POST", "/api/login", {"username": credentials["email"],
                                               "password": credentials["password"]})[1]["access_token"]
        status, before, _ = call("GET", "/api/contributor/me", token=owner)
        self.assertEqual(status, 200)
        self.assertEqual(before["effective"], "stopped")
        self.assertEqual(before["source"], "contributor-service")
        status, queued, _ = call("PUT", "/api/contributor/me", {
            "enabled": True, "upload_limit_mbps": 1,
            "monthly_limit_bytes": 1000, "cpu_limit_percent": 20,
            "schedule": {"timezone": "Asia/Shanghai", "windows": []},
            "revision": before["revision"], "request_id": "local-contrib-1",
        }, owner)
        self.assertEqual(status, 202)
        self.assertEqual(queued["effective"], "starting")
        status, starting, _ = call("GET", "/api/contributor/me", token=owner)
        self.assertEqual(status, 200)
        self.assertEqual(starting["effective"], "starting")
        admin = self.login_admin()
        status, alerts_before, _ = call("GET", "/api/admin/alerts", token=admin)
        self.assertEqual(status, 200)
        self.assertTrue(any(item["type"] == "contributor_offline" for item in alerts_before["items"]))
        status, heartbeat, _ = call("POST", "/api/contributor/heartbeat", {}, owner)
        self.assertEqual(status, 403)
        self.assertIn("可信中继", heartbeat["error"])
        status, alerts_after, _ = call("GET", "/api/admin/alerts", token=admin)
        self.assertEqual(status, 200)
        self.assertTrue(any(item["type"] == "contributor_offline" for item in alerts_after["items"]))
        probe = {"rtt_ms": 0.42, "measured_kbps": None, "probe_scope": "loopback"}
        status, self_test, _ = call("POST", "/api/contributor/self-test", {"probe": probe}, owner)
        self.assertEqual(status, 200)
        self.assertEqual(self_test["effective"], "starting")
        self.assertIsNone(self_test["online_until"])
        self.assertEqual(self_test["probe"], probe)
        self.assertEqual(self_test["self_test"]["probe_scope"], "loopback")
        self.assertGreater(self_test["self_test"]["rtt_ms"], 0)
        self.assertGreater(self_test["self_test"]["measured_kbps"], 0)
        self.assertFalse(self_test["online_confirmed"])
        status, conflict, _ = call("PUT", "/api/contributor/me", {
            "enabled": True, "revision": before["revision"]}, owner)
        self.assertEqual(status, 409)
        status, stopped, _ = call("POST", "/api/contributor/stop", {}, owner)
        self.assertEqual(status, 200)
        self.assertEqual(stopped["effective"], "stopped")
        self.assertFalse(stopped["enabled"])

    def test_points_products_and_redeem_return_idempotent_local_receipts(self):
        call = self.srv.call
        admin = self.login_admin()
        credentials = {"email": "points-redeem@qq.com", "password": secrets.token_urlsafe(16)}
        self.assertEqual(call("POST", "/api/admin/users", credentials, admin)[0], 201)
        owner = call("POST", "/api/login", {
            "username": credentials["email"], "password": credentials["password"]
        })[1]["access_token"]
        status, products, _ = call("GET", "/api/points/products", token=owner)
        self.assertEqual(status, 200)
        self.assertEqual(products["source"], "local-isolated")
        self.assertEqual([item["product_id"] for item in products["items"]],
                         ["relay-1gb", "relay-10gb"])
        status, balance, _ = call("GET", "/api/points/balance", token=owner)
        self.assertEqual(status, 200)
        self.assertEqual(balance["balance_points"], 100)
        self.assertEqual(balance["source"], "local-isolated")
        request = {"product_id": "relay-1gb", "request_id": "redeem-local-1"}
        status, receipt, _ = call("POST", "/api/points/redeem", request, owner)
        self.assertEqual(status, 201, receipt)
        self.assertEqual(receipt["status"], "settled")
        self.assertFalse(receipt["idempotent"])
        self.assertEqual(receipt["receipt"]["points"], 100)
        self.assertEqual(receipt["balance_points"], 0)
        status, duplicate, _ = call("POST", "/api/points/redeem", request, owner)
        self.assertEqual(status, 200)
        self.assertTrue(duplicate["idempotent"])
        self.assertEqual(duplicate["receipt"], receipt["receipt"])
        status, conflict, _ = call("POST", "/api/points/redeem", dict(request, product_id="relay-10gb"), owner)
        self.assertEqual(status, 409)
        self.assertNotIn("receipt", conflict)
        status, insufficient, _ = call("POST", "/api/points/redeem", {
            "product_id": "relay-1gb", "request_id": "redeem-local-2"
        }, owner)
        self.assertEqual(status, 409)
        self.assertIn("积分不足", insufficient["error"])

    def test_points_redeem_concurrent_request_is_single_ledger_entry(self):
        call = self.srv.call
        admin = self.login_admin()
        credentials = {"email": "points-race@qq.com", "password": secrets.token_urlsafe(16)}
        status, created, _ = call("POST", "/api/admin/users", credentials, admin)
        self.assertEqual(status, 201)
        owner = call("POST", "/api/login", {
            "username": credentials["email"], "password": credentials["password"]
        })[1]["access_token"]

        def race(path, token, first, second):
            barrier = threading.Barrier(2, timeout=10)

            def post(body):
                barrier.wait()
                return call("POST", path, body, token)

            with ThreadPoolExecutor(max_workers=2) as pool:
                return list(pool.map(post, [first, second]))

        redeem = "/api/points/redeem"
        request = {"product_id": "relay-1gb", "request_id": "redeem-race-1"}
        results = race(redeem, owner, request, request)
        self.assertEqual(sorted(status for status, _, _ in results), [200, 201])
        self.assertEqual(results[0][1]["receipt"], results[1][1]["receipt"])

        adjust = f"/api/admin/users/{created['user']['id']}/points"
        change = {"delta": 100, "reason": "调账回归", "request_id": request["request_id"]}
        results = race(adjust, admin, change, change)
        self.assertEqual([status for status, _, _ in results], [200, 200])
        self.assertEqual(sorted(body["idempotent"] for _, body, _ in results), [False, True])
        self.assertEqual(results[0][1]["ledger_id"], results[1][1]["ledger_id"])
        for conflict in [dict(change, delta=5), dict(change, reason="另一笔")]:
            self.assertEqual(call("POST", adjust, conflict, admin)[0], 409)

        results = race(redeem, owner, dict(request, request_id="second"), dict(request, request_id="third"))
        self.assertEqual(sorted(status for status, _, _ in results), [201, 409])
        self.assertIn("积分不足", next(body["error"] for status, body, _ in results if status == 409))
        self.assertEqual(call("GET", "/api/points/balance", token=owner)[1]["balance_points"], 0)
        ledger = call("GET", "/api/points/ledger", token=owner)[1]
        self.assertEqual(ledger["source"], "local-isolated")
        self.assertEqual([(row["route"], row["delta"]) for row in ledger["items"]],
                         [("redeem", -100), ("admin", 100), ("redeem", -100), ("welcome", 100)])

        status, created, _ = call("POST", "/api/admin/users", dict(credentials, email="adjust-first@qq.com"), admin)
        self.assertEqual(status, 201)
        path = f"/api/admin/users/{created['user']['id']}/points"
        results = race(path, admin, dict(change, delta=5), dict(change, request_id="other", delta=-5))
        self.assertEqual([status for status, _, _ in results], [200, 200])
        self.assertIn([body["balance_points"] for _, body, _ in results], [[105, 100], [100, 95]])

    def test_points_legacy_rules_zero_prices_and_replay_after_repricing(self):
        with tempfile.TemporaryDirectory() as tmp, closing(ServerHarness(tmp)) as server:
            call = server.call
            admin = call("POST", "/api/login", {
                "username": server.cfg.bootstrap_admin_email, "password": server.cfg.bootstrap_admin_password,
            })[1]["access_token"]
            with closing(db.connect(server.cfg.db_path)) as conn, conn:
                conn.execute("INSERT INTO console_settings VALUES('points_rules',?,0)",
                             (json.dumps({"points_per_gb": 65, "initial_points": 0}),))
            path = "/api/admin/rules"
            old = call("GET", path, token=admin)[1]
            self.assertEqual(old["rules"]["points_per_gb"], 65)
            self.assertEqual(old["rules"]["redeem_10gb_points"], 800)
            rules = {"rule_version": old["rule_version"], "redeem_1gb_points": 0, "redeem_10gb_points": 0}
            self.assertEqual(call("PUT", path, dict(rules, redeem_1gb_points=0.5), admin)[0], 400)
            status, saved, _ = call("PUT", path, rules, admin)
            self.assertEqual(status, 200)
            self.assertEqual(call("PUT", path, rules, admin)[0], 409)
            self.assertEqual(call("GET", "/api/points/balance", token=admin)[1]["balance_points"], 0)
            products = call("GET", "/api/points/products", token=admin)[1]["products"]
            self.assertEqual([p["points_cost"] for p in products], [0, 0])
            request = {"product_id": "relay-10gb", "request_id": "free"}
            status, free, _ = call("POST", "/api/points/redeem", request, admin)
            self.assertEqual(status, 201)
            self.assertEqual(free["receipt"]["points"], 0)
            update = {"rule_version": saved["rule_version"], "redeem_10gb_points": 25}
            self.assertEqual(call("PUT", path, update, admin)[0], 200)
            updated = call("GET", "/api/points/products", token=admin)[1]["items"]
            self.assertEqual([p["points_cost"] for p in updated], [0, 25])
            status, replay, _ = call("POST", "/api/points/redeem", request, admin)
            self.assertEqual(status, 200)
            self.assertEqual(replay["receipt"], free["receipt"])
            self.assertEqual(replay["rule_version"], free["rule_version"])
            self.assertEqual(call("POST", "/api/points/redeem", dict(request, request_id="paid"), admin)[0], 409)

    def test_16_admin_relay_directory_metadata_and_revision(self):
        admin = self.login_admin()
        key = "A" * 43 + "="
        body = {
            "name": "目录回归节点", "endpoint": "192.168.64.201:32118", "region": "上海",
            "carrier": "测试运营商", "bandwidth_mbps": 2000, "weight": 80,
            "public_key": key, "kind": "official",
        }
        status, created, _ = self.srv.call("POST", "/api/admin/relays", body, admin)
        self.assertEqual(status, 201, created)
        self.assertEqual(created["config_revision"], 1)
        status, directory, _ = self.srv.call("GET", "/api/admin/relays?schema=2", token=admin)
        self.assertEqual(status, 200)
        node = next(item for item in directory["items"] if item["id"] == created["id"])
        self.assertEqual(node["bandwidth_mbps"], 2000)
        status, updated, _ = self.srv.call(
            "PATCH", f"/api/admin/relays/{node['id']}",
            {"config_revision": node["config_revision"], "changes": {**body, "name": "目录回归节点2"}, "reason": "回归"}, admin,
        )
        self.assertEqual(status, 200, updated)
        self.assertGreater(updated["revision"], directory["revision"])
        self.assertEqual(updated["config_revision"], 2)
        status, conflict, _ = self.srv.call(
            "PATCH", f"/api/admin/relays/{node['id']}",
            {"config_revision": 1, "changes": body, "reason": "旧版本"}, admin,
        )
        self.assertEqual(status, 409, conflict)
        status, disabled, _ = self.srv.call(
            "POST", f"/api/admin/relays/{node['id']}/disable", {"reason": "回归停用"}, admin,
        )
        self.assertEqual(status, 200, disabled)
        self.assertFalse(disabled["enabled"])


    def test_99_feedback_requires_auth_filters_and_detail(self):
        """Feedback is authenticated, bounded, filterable, and inspectable by admins."""
        status, data, _ = self.srv.call(
            "POST", "/api/feedback", {"payload": {"event": "no-secret"}, "device_id": "dev-42"}
        )
        self.assertEqual(status, 401, data)

        token = self.login_admin()
        payload = {
            "version": "1.1.13-rc2",
            "stages": {"capture_fps": 55, "encode_fps": 54, "send_ms": 3},
            "error": "diagnostic-only",
        }
        status, created, _ = self.srv.call(
            "POST", "/api/feedback",
            {
                "payload": payload,
                "summary": "帧率诊断",
                "device_id": "dev-42",
                "product_version": "1.1.13-rc2",
                "channel": "rc",
                "source": "web",
            },
            token=token,
        )
        self.assertEqual(status, 201, created)
        self.assertTrue(created["ok"])
        feedback_id = created["feedback_id"]
        self.assertEqual(created["source"], "production")

        status, listing, _ = self.srv.call("GET", "/api/admin/feedback?device_id=dev-42&version=1.1.13", token=token)
        self.assertEqual(status, 200, listing)
        self.assertEqual(len(listing["items"]), 1)
        self.assertEqual(listing["items"][0]["device_id"], "dev-42")
        self.assertEqual(listing["items"][0]["product_version"], "1.1.13-rc2")
        self.assertEqual(listing["feedback"], listing["items"])

        status, detail, _ = self.srv.call("GET", f"/api/admin/feedback/{feedback_id}", token=token)
        self.assertEqual(status, 200, detail)
        self.assertEqual(detail["payload"]["stages"]["capture_fps"], 55)
        self.assertEqual(detail["source"], "web")

        # A non-admin bearer may submit but cannot inspect the admin list.
        status, data, _ = self.srv.call(
            "POST", "/api/admin/users",
            {"email": "feedback-user@gmail.com", "password": "FeedbackPass123"},
            token=token,
        )
        self.assertEqual(status, 201, data)
        user_token = self.srv.call(
            "POST", "/api/login",
            {"username": "feedback-user@gmail.com", "password": "FeedbackPass123", "type": "account"},
        )[1]["access_token"]
        self.assertEqual(self.srv.call("GET", "/api/admin/feedback", token=user_token)[0], 403)

        oversized = "x" * (3 * 1024 * 1024 + 1)
        status, data, _ = self.srv.call("POST", "/api/feedback", {"payload": oversized}, token=token)
        self.assertEqual(status, 413, data)


class PasswordAndTurnstileTest(unittest.TestCase):
    def test_hash_roundtrip(self):
        stored = security.hash_password("Secret123")
        self.assertTrue(stored.startswith("pbkdf2_sha256$"))
        self.assertTrue(security.verify_password("Secret123", stored))
        self.assertFalse(security.verify_password("Secret124", stored))
        self.assertFalse(security.verify_password("Secret123", "garbage"))

    def test_legacy_formats(self):
        # raw sha256 hex
        raw = hashlib.sha256(b"pass1234").hexdigest()
        self.assertTrue(security.verify_password("pass1234", raw, "legacy"))
        self.assertFalse(security.verify_password("wrong", raw, "legacy"))
        # salt$sha256(salt+password)
        salt = "abc123"
        hashed = hashlib.sha256((salt + "pass1234").encode()).hexdigest()
        self.assertTrue(security.verify_password("pass1234", f"{salt}${hashed}", "legacy"))
        self.assertTrue(security.verify_password("pass1234", hashed, "legacy", salt))
        # pbkdf2_sha256$iter$salt$hex
        dk = hashlib.pbkdf2_hmac("sha256", b"pass1234", b"somesalt", 1000).hex()
        self.assertTrue(security.verify_password("pass1234", f"pbkdf2_sha256$1000$somesalt${dk}", "legacy"))
        self.assertTrue(security.verify_password("pass1234", f"pbkdf2:sha256:1000$somesalt${dk}", "legacy"))

    def test_turnstile_verify(self):
        captured = {}

        class FakeHandler(urllib.request.BaseHandler):
            pass

        # tiny local siteverify stub
        from http.server import BaseHTTPRequestHandler, HTTPServer

        class Stub(BaseHTTPRequestHandler):
            def do_POST(self):  # noqa: N802
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length).decode()
                captured["body"] = body
                ok = "response=good-token" in body and "secret=test-secret" in body
                payload = json.dumps({"success": ok}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)

            def log_message(self, *args):
                pass

        stub = HTTPServer(("127.0.0.1", 0), Stub)
        thread = threading.Thread(target=stub.serve_forever, daemon=True)
        thread.start()
        try:
            cfg = Config()
            cfg.dev_mode = False
            cfg.turnstile_secret_key = "test-secret"
            cfg.turnstile_verify_url = f"http://127.0.0.1:{stub.server_address[1]}/siteverify"
            self.assertTrue(turnstile.turnstile_required(cfg))
            self.assertTrue(turnstile.verify_turnstile(cfg, "good-token", "1.2.3.4"))
            self.assertIn("secret=test-secret", captured["body"])
            self.assertFalse(turnstile.verify_turnstile(cfg, "bad-token", "1.2.3.4"))
            self.assertFalse(turnstile.verify_turnstile(cfg, "", "1.2.3.4"))
            # dev mode without a secret skips verification
            dev = Config()
            dev.dev_mode = True
            self.assertFalse(turnstile.turnstile_required(dev))
            self.assertTrue(turnstile.verify_turnstile(dev, ""))
            # non-dev without a secret fails closed
            prod = Config()
            prod.dev_mode = False
            self.assertTrue(turnstile.turnstile_required(prod))
            self.assertFalse(turnstile.verify_turnstile(prod, "anything"))
        finally:
            stub.shutdown()
            stub.server_close()


class MigrationTest(unittest.TestCase):
    def test_points_conflicting_legacy_requests_preserve_ledger(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "legacy.db")
            with closing(db.connect(path)) as conn, conn:
                conn.executescript("""
                    CREATE TABLE points_ledger(id INTEGER PRIMARY KEY, user_id INTEGER, delta INTEGER,
                        balance_after INTEGER, reason TEXT, route TEXT, actor_id INTEGER,
                        request_id TEXT NOT NULL DEFAULT '', created_at INTEGER);
                    INSERT INTO points_ledger VALUES(1,1,5,5,'调整','admin',2,'same',1);
                    INSERT INTO points_ledger VALUES(2,1,5,10,'调整','admin',2,'same',2);
                """)
                original = conn.execute("SELECT * FROM points_ledger ORDER BY id").fetchall()
            with self.assertRaisesRegex(RuntimeError, "备份.*对账"):
                db.init_db(path)
            with closing(db.connect(path)) as conn, conn:
                self.assertEqual(conn.execute("SELECT * FROM points_ledger ORDER BY id").fetchall(), original)
                conn.execute("UPDATE points_ledger SET request_id='other' WHERE id=2")
            db.init_db(path)
            db.init_db(path)
            with closing(db.connect(path)) as conn, self.assertRaises(sqlite3.IntegrityError):
                conn.execute("UPDATE points_ledger SET request_id='same' WHERE id=2")

    def _make_old_db(self, path: str):
        conn = sqlite3.connect(path)
        conn.executescript(
            """
            CREATE TABLE users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                username TEXT UNIQUE,
                email TEXT,
                password TEXT,
                salt TEXT,
                is_admin INTEGER DEFAULT 0,
                created_at TEXT
            );
            CREATE TABLE address_books (
                user_id INTEGER PRIMARY KEY,
                data TEXT
            );
            CREATE TABLE invite_codes (
                code TEXT PRIMARY KEY,
                used_by INTEGER,
                max_uses INTEGER,
                note TEXT
            );
            """
        )
        pw1 = hashlib.sha256(b"oldpass1").hexdigest()
        salt2 = "s4lt"
        pw2 = hashlib.sha256((salt2 + "oldpass2").encode()).hexdigest()
        conn.execute(
            "INSERT INTO users(id, username, email, password, salt, is_admin, created_at) VALUES(1,'oldadmin','oldadmin@qq.com',?, '', 1, '2026-01-02 03:04:05')",
            (pw1,),
        )
        conn.execute(
            "INSERT INTO users(id, username, email, password, salt, is_admin, created_at) VALUES(2,'olduser','olduser@gmail.com',?, ?, 0, 1767225600)",
            (pw2, salt2),
        )
        ab1 = {"tags": ["家"], "peers": [{"id": "555666777", "alias": "家里电脑", "tags": ["家"]}], "tag_colors": "{}"}
        ab2 = {"tags": [], "peers": [], "tag_colors": "{}"}
        conn.execute("INSERT INTO address_books(user_id, data) VALUES(1, ?)", (json.dumps(ab1),))
        conn.execute("INSERT INTO address_books(user_id, data) VALUES(2, ?)", (json.dumps(ab2),))
        conn.execute("INSERT INTO invite_codes(code, used_by, max_uses, note) VALUES('OLDCODE1', 2, 1, '旧邀请码')")
        conn.execute("INSERT INTO invite_codes(code, used_by, max_uses, note) VALUES('OLDCODE2', NULL, 3, '未用')")
        conn.commit()
        conn.close()

    def test_migration_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            old_path = os.path.join(tmp, "old.db")
            new_path = os.path.join(tmp, "new.db")
            self._make_old_db(old_path)

            # dry run leaves no new db file
            report = run_migration(old_path, new_path, dry_run=True)
            self.assertFalse(os.path.exists(new_path))
            self.assertEqual(report["users_migrated"], 2)
            self.assertEqual(report["address_books_migrated"], 2)

            report = run_migration(old_path, new_path, dry_run=False)
            self.assertEqual(report["users_migrated"], 2)
            self.assertEqual(report["address_books_migrated"], 2)
            self.assertEqual(report["invite_codes_migrated"], 2)
            self.assertIn("users", report["detected"])

            conn = db.connect(new_path)
            try:
                users = {r["username"]: r for r in conn.execute("SELECT * FROM users")}
                self.assertEqual(set(users), {"oldadmin", "olduser"})
                self.assertEqual(users["oldadmin"]["is_admin"], 1)
                self.assertEqual(users["oldadmin"]["email"], "oldadmin@qq.com")
                self.assertEqual(users["olduser"]["email"], "olduser@gmail.com")
                self.assertEqual(users["olduser"]["password_scheme"], "legacy")
                self.assertEqual(users["olduser"]["legacy_salt"], "s4lt")
                # legacy passwords verify
                self.assertTrue(security.verify_password("oldpass1", users["oldadmin"]["password_hash"], "legacy", ""))
                self.assertTrue(
                    security.verify_password(
                        "oldpass2", users["olduser"]["password_hash"], "legacy", users["olduser"]["legacy_salt"]
                    )
                )
                ab = conn.execute("SELECT data FROM address_books WHERE user_id = 1").fetchone()
                self.assertEqual(json.loads(ab["data"])["peers"][0]["id"], "555666777")
                invites = {r["code"]: r for r in conn.execute("SELECT * FROM invite_codes")}
                self.assertEqual(invites["OLDCODE1"]["used_count"], 1)
                self.assertEqual(invites["OLDCODE2"]["used_count"], 0)
                self.assertEqual(invites["OLDCODE2"]["max_uses"], 3)
            finally:
                conn.close()

            # old db was not modified
            old_conn = sqlite3.connect(old_path)
            try:
                self.assertEqual(old_conn.execute("SELECT COUNT(*) FROM users").fetchone()[0], 2)
                cols = [r[1] for r in old_conn.execute("PRAGMA table_info(users)")]
                self.assertNotIn("password_scheme", cols)
            finally:
                old_conn.close()

            # running again on a populated target is refused
            with self.assertRaises(RuntimeError):
                run_migration(old_path, new_path)


class DeviceDedupeTest(unittest.TestCase):
    def test_renamed_uuid_keeps_newest_and_unknown_uuid_stays_distinct(self):
        rows = [
            {"user_id": 7, "id": "old-id", "uuid": "stable-uuid", "last_seen": 10, "updated_at": 10},
            {"user_id": 7, "id": "new-id", "uuid": "stable-uuid", "last_seen": 20, "updated_at": 20},
            {"user_id": 7, "id": "other-id", "uuid": "other-uuid", "last_seen": 30, "updated_at": 30},
            {"user_id": 7, "id": "no-uuid-a", "uuid": "", "last_seen": 40, "updated_at": 40},
            {"user_id": 7, "id": "no-uuid-b", "uuid": "", "last_seen": 50, "updated_at": 50},
            {"user_id": 8, "id": "same-id", "uuid": "stable-uuid", "last_seen": 60, "updated_at": 60},
        ]
        result = Api._dedupe_device_rows(rows)
        self.assertEqual({(row["user_id"], row["id"]) for row in result}, {
            (7, "new-id"), (7, "other-id"), (7, "no-uuid-a"), (7, "no-uuid-b"), (8, "same-id"),
        })


if __name__ == "__main__":
    unittest.main(verbosity=2)


