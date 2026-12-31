"""HTTP API for the MuMuDesk account console.

Compatible with the endpoints the MuMuDesk client already uses:
  POST /api/login-options
  POST /api/login
  POST /api/currentUser
  POST /api/logout
  POST /api/ab/get
  POST /api/ab
  POST /api/ab/groups/get
  POST /api/ab/groups
  POST /api/ab/vault/get
  POST /api/ab/vault
  POST /api/client/register/send_code
  POST /api/client/register
  POST /api/sysinfo
  POST /api/heartbeat
  POST /api/devices/deploy
  POST /api/devices/status
"""

from __future__ import annotations

import base64
import collections
import hashlib
import hmac
import json
import logging
import re
import secrets
import threading
import time
import urllib.parse
from pathlib import Path
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional, Tuple

from . import db, mailer, security, turnstile
from .config import Config
from .web_gateway import WebGatewayError, WebGatewayRegistry, WebGatewayUnavailable

log = logging.getLogger("mumudesk.api")

EMAIL_RE = re.compile(r"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$")
USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{3,20}$")
SESSION_TOUCH_INTERVAL = 60
LOGIN_FAILURE_WINDOW = 600
LOGIN_FAILURE_LIMIT = 10


class ApiError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


@dataclass
class Request:
    method: str
    path: str
    query: Dict[str, List[str]] = field(default_factory=dict)
    headers: Dict[str, str] = field(default_factory=dict)
    body: bytes = b""
    client_ip: str = ""


@dataclass
class Response:
    status: int
    body: bytes = b""
    content_type: str = "application/json; charset=utf-8"
    headers: Dict[str, str] = field(default_factory=dict)


def json_response(payload: Any, status: int = 200) -> Response:
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    return Response(status=status, body=body, content_type="application/json; charset=utf-8")


def text_response(text: str, status: int = 200) -> Response:
    return Response(status=status, body=text.encode("utf-8"), content_type="text/plain; charset=utf-8")


def normalize_email(value: Any) -> str:
    return str(value or "").strip().lower()


class Api:
    def __init__(self, cfg: Config):
        self.cfg = cfg
        self.web_gateway = WebGatewayRegistry(cfg)
        self._fail_lock = threading.Lock()
        self._login_failures: Dict[str, List[float]] = collections.defaultdict(list)
        self.routes: List[Tuple[str, str, Callable[..., Response]]] = [
            ("GET", r"/api/health", self.health),
            ("GET", r"/api/updates/windows/(manifest\.json|chunks/[0-9a-f]{64})", self.update_file),
            ("GET", r"/api/config", self.get_config),
            ("POST", r"/api/login-options", self.login_options),
            ("POST", r"/api/login", self.login),
            ("POST", r"/api/currentUser", self.current_user),
            ("POST", r"/api/logout", self.logout),
            ("POST", r"/api/ab/get", self.ab_get),
            ("POST", r"/api/ab", self.ab_set),
            ("POST", r"/api/ab/groups/get", self.groups_get),
            ("POST", r"/api/ab/groups", self.groups_set),
            ("POST", r"/api/ab/vault/get", self.vault_get),
            ("POST", r"/api/ab/vault", self.vault_set),
            ("POST", r"/api/sysinfo", self.sysinfo),
            ("POST", r"/api/heartbeat", self.heartbeat),
            ("POST", r"/api/relay/authorize", self.web_relay_authorize),
            ("POST", r"/api/web/sessions", self.web_session_create),
            ("POST", r"/api/web/sessions/([A-Za-z0-9_-]{1,128})/relay", self.web_session_relay),
            ("DELETE", r"/api/web/sessions/([A-Za-z0-9_-]{1,128})", self.web_session_delete),
            ("POST", r"/api/devices/deploy", self.devices_deploy),
            ("POST", r"/api/devices/status", self.devices_status),
            ("POST", r"/api/register/send_code", self.register_send_code),
            ("POST", r"/api/register/code", self.register_send_code),
            ("POST", r"/api/register", self.register),
            ("POST", r"/api/client/register/send_code", self.register_send_code),
            ("POST", r"/api/client/register", self.register),
            ("GET", r"/api/console/devices", self.console_devices),
            ("POST", r"/api/account/profile", self.account_profile),
            ("POST", r"/api/account/password", self.account_password),
            ("GET", r"/api/account/invite_codes", self.account_invite_codes),
            ("GET", r"/api/account/invite", self.account_invite),
            ("POST", r"/api/account/invite/reset", self.account_invite_reset),
            ("GET", r"/api/admin/users", self.admin_users),
            ("POST", r"/api/admin/users", self.admin_user_create),
            ("POST", r"/api/admin/users/(\d+)/status", self.admin_user_status),
            ("POST", r"/api/admin/users/(\d+)/password", self.admin_user_password),
            ("POST", r"/api/admin/users/(\d+)/admin", self.admin_user_admin),
            ("POST", r"/api/admin/users/(\d+)/points", self.admin_user_points),
            ("GET", r"/api/admin/devices", self.admin_devices),
            ("POST", r"/api/admin/devices/([^/]+)/(freeze|ban|unfreeze|unban|unbind|force-offline)", self.admin_device_action),
            ("GET", r"/api/admin/devices/([^/]+)/history", self.admin_device_history),
            ("GET", r"/api/admin/invite_codes", self.admin_invite_codes),
            ("POST", r"/api/admin/invite_codes", self.admin_invite_create),
            ("POST", r"/api/admin/invite_codes/([^/]+)/disable", self.admin_invite_disable),
            ("DELETE", r"/api/admin/invite_codes/([^/]+)", self.admin_invite_delete),
            ("GET", r"/api/admin/overview", self.admin_overview),
            ("GET", r"/api/admin/alerts", self.admin_alerts),
            ("GET", r"/api/admin/rules", self.admin_rules),
            ("PUT", r"/api/admin/rules", self.admin_rules_update),
            ("GET", r"/api/admin/points/ledger", self.admin_points_ledger),
            ("GET", r"/api/admin/announcements", self.admin_announcements),
            ("POST", r"/api/admin/announcements", self.admin_announcement_create),
            ("GET", r"/api/points/balance", self.points_balance),
            ("GET", r"/api/points/ledger", self.points_ledger),
            ("GET", r"/api/points/products", self.points_products),
            ("POST", r"/api/points/redeem", self.points_redeem),
            ("POST", r"/api/feedback", self.feedback_create),
            ("GET", r"/api/admin/feedback", self.admin_feedback),
            ("GET", r"/api/admin/feedback/(\d+)", self.admin_feedback_detail),
        ]
        from .relays import RelayRegistry
        self.routes.extend(RelayRegistry(self).routes())
        # Contributor settings are production-capable only when explicitly
        # enabled.  Keep the old loopback fixture available in dev mode so
        # local tests remain isolated, but never expose it by default.
        if cfg.contributor_enabled or (cfg.dev_mode and cfg.host in ("127.0.0.1", "::1")):
            from .contributor import ContributorRegistry
            self.routes.extend(ContributorRegistry(self).routes())
        from .connections import ConnectionHistory
        self.routes.extend(ConnectionHistory(self).routes())
        from .usage import RelaySessionUsage
        self.routes.extend(RelaySessionUsage(self).routes())

    # ------------------------------------------------------------------ plumbing

    def dispatch(self, req: Request) -> Response:
        try:
            for method, pattern, handler in self.routes:
                if method != req.method:
                    continue
                match = re.fullmatch(pattern, req.path)
                if match:
                    args = [urllib.parse.unquote(g) for g in match.groups()]
                    return handler(req, *args)
            if req.path.startswith("/api/"):
                raise ApiError(404, "接口不存在")
            raise ApiError(404, "Not found")
        except ApiError as exc:
            return json_response({"error": exc.message}, exc.status)
        except turnstile.TurnstileError:
            return json_response({"error": "人机验证服务暂不可用，请稍后重试"}, 503)
        except Exception:  # pragma: no cover - safety net
            log.exception("unhandled error for %s %s", req.method, req.path)
            return json_response({"error": "服务器内部错误，请稍后重试"}, 500)

    def update_file(self, req: Request, name: str) -> Response:
        if not self.cfg.update_dir:
            raise ApiError(404, "没有可用的更新源")
        root = Path(self.cfg.update_dir).resolve()
        path = (root / name).resolve()
        if root not in path.parents or not path.is_file():
            raise ApiError(404, "找不到更新文件")
        manifest = name == "manifest.json"
        with path.open("rb") as file:
            content = file.read(1048577)
        if len(content) > 1048576:
            raise ApiError(500, "更新文件超过大小限制")
        return Response(200, content, "application/json" if manifest else "application/octet-stream",
                        {"Cache-Control": "no-store" if manifest else "public, max-age=86400, immutable"})

    def _db(self):
        return db.connect(self.cfg.db_path)

    def _json(self, req: Request) -> Dict[str, Any]:
        if not req.body:
            return {}
        if len(req.body) > self.cfg.max_body_bytes:
            raise ApiError(413, "请求体过大")
        try:
            data = json.loads(req.body.decode("utf-8"))
        except (ValueError, RecursionError):
            raise ApiError(400, "请求格式错误")
        if not isinstance(data, dict):
            raise ApiError(400, "请求格式错误")
        return data

    def _auth(self, conn, req: Request):
        header = req.headers.get("authorization", "")
        if not header.lower().startswith("bearer "):
            raise ApiError(401, "Invalid token")
        token = header[7:].strip()
        if not token:
            raise ApiError(401, "Invalid token")
        th = security.token_hash(token)
        row = conn.execute(
            "SELECT s.token_hash AS session_token_hash, s.expires_at AS session_expires_at,"
            " s.last_used_at AS session_last_used_at, u.*"
            " FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token_hash = ?",
            (th,),
        ).fetchone()
        if row is None:
            raise ApiError(401, "Invalid token")
        now = db.now_ts()
        if row["session_expires_at"] <= now:
            conn.execute("DELETE FROM sessions WHERE token_hash = ?", (th,))
            conn.commit()
            raise ApiError(401, "Invalid token")
        if row["status"] == 0:
            raise ApiError(403, "Account disabled")
        if now - row["session_last_used_at"] > SESSION_TOUCH_INTERVAL:
            conn.execute("UPDATE sessions SET last_used_at = ? WHERE token_hash = ?", (now, th))
            conn.commit()
        return row

    def _require_admin(self, conn, req: Request):
        user = self._auth(conn, req)
        if not user["is_admin"]:
            raise ApiError(403, "没有管理员权限")
        return user

    @staticmethod
    def _user_payload(user) -> Dict[str, Any]:
        return {
            "id": user["id"],
            "name": user["username"],
            "username": user["username"],
            "display_name": user["display_name"],
            "avatar": user["avatar"],
            "email": user["email"],
            "note": user["note"],
            "status": user["status"],
            "is_admin": bool(user["is_admin"]),
            "created_at": user["created_at"],
        }

    # ------------------------------------------------------------------ login throttling

    @staticmethod
    def _login_key(ip: str, ident: str) -> str:
        return f"{ip}|{ident.strip().lower()}"

    def _login_blocked(self, ip: str, ident: str) -> bool:
        key = self._login_key(ip, ident)
        cutoff = time.time() - LOGIN_FAILURE_WINDOW
        with self._fail_lock:
            attempts = [t for t in self._login_failures.get(key, []) if t >= cutoff]
            if attempts:
                self._login_failures[key] = attempts
            else:
                self._login_failures.pop(key, None)
            return len(attempts) >= LOGIN_FAILURE_LIMIT

    def _login_failed(self, ip: str, ident: str) -> None:
        key = self._login_key(ip, ident)
        with self._fail_lock:
            self._login_failures[key].append(time.time())

    def _login_clear(self, ip: str, ident: str) -> None:
        with self._fail_lock:
            self._login_failures.pop(self._login_key(ip, ident), None)

    # ------------------------------------------------------------------ helpers

    def _turnstile_token(self, body: Dict[str, Any]) -> str:
        for key in ("turnstile_token", "turnstileToken", "cf-turnstile-response", "token"):
            value = body.get(key)
            if isinstance(value, str) and value.strip():
                return value.strip()
        return ""

    def _validate_register_email(self, email: str) -> None:
        if not email or len(email) > 254 or not EMAIL_RE.match(email):
            raise ApiError(400, "邮箱格式不正确")
        domain = email.rsplit("@", 1)[-1].lower()
        if domain not in self.cfg.register_domains:
            allowed = " / ".join(self.cfg.register_domains)
            raise ApiError(400, f"仅支持 {allowed} 邮箱注册")

    def _derive_username(self, conn, email: str) -> str:
        base = email.split("@", 1)[0]
        base = re.sub(r"[^A-Za-z0-9_.-]", "_", base).strip("._-") or "user"
        base = base[:16]
        if not conn.execute("SELECT 1 FROM users WHERE username = ? COLLATE NOCASE", (base,)).fetchone():
            return base
        for _ in range(30):
            candidate = f"{base}{secrets.randbelow(9000) + 1000}"
            if not conn.execute("SELECT 1 FROM users WHERE username = ? COLLATE NOCASE", (candidate,)).fetchone():
                return candidate
        return f"user{secrets.token_hex(4)}"

    @staticmethod
    def _to_text(value: Any, limit: int = 2000) -> str:
        if value is None:
            return ""
        if isinstance(value, str):
            return value[:limit]
        try:
            return json.dumps(value, ensure_ascii=False)[:limit]
        except (TypeError, ValueError):
            return str(value)[:limit]

    def _device_json(self, row, now: int, owner: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        last_seen = row["last_seen"]
        online = bool(last_seen is not None and now - last_seen <= self.cfg.online_window)
        data: Dict[str, Any] = {
            "id": row["id"],
            "uuid": row["uuid"],
            "device_ref": row["device_ref"],
            "source_ip": row["source_ip"],
            "policy": row["policy"],
            "hbbs_enforced": None if row["hbbs_enforced"] is None else bool(row["hbbs_enforced"]),
            "revision": row["revision"],
            "hostname": row["hostname"],
            "os": row["os"],
            "version": row["version"],
            "cpu": row["cpu"],
            "memory": row["memory"],
            "conns": row["conns"],
            "online": online,
            "last_seen": last_seen,
            "last_sysinfo": row["last_sysinfo"],
            "created_at": row["created_at"],
            "updated_at": row["updated_at"],
        }
        if owner is not None:
            data.update(owner)
        return data

    @staticmethod
    def _dedupe_device_rows(rows) -> List[Any]:
        """Collapse old-ID tombstones by account + stable device UUID.

        A UUID is the authoritative identity when present. The newest heartbeat is
        retained so the console never counts a renamed device twice.
        """
        selected: Dict[Tuple[Any, str], Any] = {}
        for row in rows:
            key = (row["user_id"], row["uuid"]) if row["uuid"] else (row["user_id"], "id:" + row["id"])
            previous = selected.get(key)
            if previous is None or ((row["last_seen"] or 0), (row["updated_at"] or 0)) > ((previous["last_seen"] or 0), (previous["updated_at"] or 0)):
                selected[key] = row
        return list(selected.values())

    @staticmethod
    def _device_ref() -> str:
        return "dev-" + secrets.token_urlsafe(18).replace("-", "_").replace("+", "_")

    def _record_device_event(self, conn, device_ref: str, event: str, *, old_id: str = "",
                             device_id: str = "", source_ip: str = "", result: str = "") -> None:
        conn.execute(
            "INSERT INTO device_events(device_ref, event, old_id, device_id, source_ip, result, at)"
            " VALUES(?,?,?,?,?,?,?)",
            (device_ref, event, old_id, device_id, source_ip, result, db.now_ts()),
        )

    def _invite_json(self, row, now: int, owner: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        disabled = bool(row["disabled"])
        expired = bool(row["expires_at"] is not None and row["expires_at"] <= now)
        data: Dict[str, Any] = {
            "code": row["code"],
            "note": row["note"],
            "owner_user_id": row["owner_user_id"],
            "max_uses": row["max_uses"],
            "used_count": row["used_count"],
            "disabled": disabled,
            "expired": expired,
            "expires_at": row["expires_at"],
            "created_at": row["created_at"],
            "available": (not disabled) and (not expired) and row["used_count"] < row["max_uses"],
        }
        if owner is not None:
            data.update(owner)
        return data

    # ------------------------------------------------------------------ public

    def health(self, req: Request) -> Response:
        return json_response({"ok": True, "time": db.now_ts()})

    def get_config(self, req: Request) -> Response:
        return json_response(
            {
                "site_name": self.cfg.site_name,
                "public_url": self.cfg.public_url,
                "version": self.cfg.app_version,
                "dev_mode": self.cfg.dev_mode,
                "turnstile_site_key": self.cfg.turnstile_site_key,
                "turnstile_required": turnstile.turnstile_required(self.cfg),
                "register_domains": list(self.cfg.register_domains),
                "password_min_length": self.cfg.password_min_length,
                "email_code_ttl": self.cfg.email_code_ttl,
            }
        )

    def login_options(self, req: Request) -> Response:
        return json_response([])

    def login(self, req: Request) -> Response:
        body = self._json(req)
        login_type = str(body.get("type") or "account").strip()
        if login_type != "account":
            raise ApiError(400, "不支持的登录方式")
        ident = str(body.get("username") or body.get("email") or "").strip()
        password = str(body.get("password") or "")
        if not ident or not password:
            raise ApiError(400, "请输入账号和密码")
        if self._login_blocked(req.client_ip, ident):
            raise ApiError(429, "尝试次数过多，请稍后再试")
        conn = self._db()
        try:
            user = db.user_by_identifier(conn, ident)
            if user is None or not security.verify_password(
                password, user["password_hash"], user["password_scheme"], user["legacy_salt"]
            ):
                self._login_failed(req.client_ip, ident)
                raise ApiError(401, "Wrong username or password")
            if user["status"] == 0:
                raise ApiError(403, "Account disabled")
            now = db.now_ts()
            if user["password_scheme"] == "legacy":
                # Upgrade a migrated legacy hash to the current scheme on first login.
                conn.execute(
                    "UPDATE users SET password_hash = ?, password_scheme = 'pbkdf2_sha256',"
                    " legacy_salt = '', updated_at = ? WHERE id = ?",
                    (security.hash_password(password), now, user["id"]),
                )
            token = security.new_token()
            expires_at = now + self.cfg.session_days * 86400
            info = json.dumps(
                {"deviceInfo": body.get("deviceInfo") or {}, "ip": req.client_ip},
                ensure_ascii=False,
            )[:2000]
            conn.execute(
                "INSERT INTO sessions(token_hash, user_id, created_at, expires_at, last_used_at, info)"
                " VALUES(?,?,?,?,?,?)",
                (security.token_hash(token), user["id"], now, expires_at, now, info),
            )
            device_id = str(body.get("id") or "").strip()
            device_uuid = str(body.get("uuid") or "").strip()
            if device_id and len(device_id) <= 128:
                self._touch_device(conn, user["id"], device_id, device_uuid, now)
            conn.commit()
            self._login_clear(req.client_ip, ident)
            return json_response(
                {
                    "type": "access_token",
                    "access_token": token,
                    "user": self._user_payload(user),
                }
            )
        finally:
            conn.close()

    def _touch_device(self, conn, user_id: int, device_id: str, device_uuid: str, now: int) -> None:
        row = conn.execute(
            "SELECT id FROM devices WHERE user_id = ? AND id = ?", (user_id, device_id)
        ).fetchone()
        if row is None:
            device_ref = self._device_ref()
            conn.execute(
                "INSERT INTO devices(user_id, id, uuid, device_ref, source_ip, last_seen, created_at, updated_at)"
                " VALUES(?,?,?,?,?,?,?,?)",
                (user_id, device_id, device_uuid[:256], device_ref, "", now, now, now),
            )
            self._record_device_event(conn, device_ref, "register", device_id=device_id)
        else:
            conn.execute(
                "UPDATE devices SET uuid = CASE WHEN ? != '' THEN ? ELSE uuid END,"
                " last_seen = ?, updated_at = ? WHERE user_id = ? AND id = ?",
                (device_uuid[:256], device_uuid[:256], now, now, user_id, device_id),
            )

    def _web_device(self, conn, user, device_id: str) -> Dict[str, Any]:
        """Resolve an online device through the trusted directory and heartbeat."""
        device_id = str(device_id or "").strip()
        if not device_id or len(device_id) > 128:
            raise ApiError(400, "设备 ID 格式错误")
        try:
            revision, entries = self.web_gateway.directory.load()
        except WebGatewayError as exc:
            raise ApiError(503, str(exc)) from exc
        entry = entries.get(device_id)
        if entry is None:
            raise ApiError(503, "可信设备目录没有该设备")
        row = conn.execute(
            "SELECT * FROM devices WHERE id = ? AND uuid = ? "
            "ORDER BY last_seen DESC, updated_at DESC, user_id DESC LIMIT 1",
            (device_id, entry["uuid"]),
        ).fetchone()
        if row is None or not row["uuid"] or entry["uuid"] != row["uuid"]:
            raise ApiError(409, "设备 UUID 与可信目录不匹配")
        if row["policy"] != "active":
            raise ApiError(403, "设备当前策略禁止 Web 远控")
        last_seen = row["last_seen"]
        if last_seen is None or db.now_ts() - last_seen > self.cfg.online_window:
            raise ApiError(409, "设备不在线，无法建立 Web 会话")
        result = dict(entry)
        result["directory_revision"] = revision
        result["device_uuid"] = row["uuid"]
        result["owner_user_id"] = int(row["user_id"])
        return result

    def web_relay_authorize(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            device_id = str(body.get("peer_id") or body.get("device_id") or "").strip()
            requested_route = str(body.get("requested_route") or "auto").strip().lower()
            row = self._web_device(conn, user, device_id)
            try:
                result = self.web_gateway.authorize(user["id"], device_id, requested_route, row)
            except WebGatewayError as exc:
                raise ApiError(503, str(exc)) from exc
            return json_response(result)
        finally:
            conn.close()

    def web_session_create(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            device_id = str(body.get("peer_id") or body.get("device_id") or "").strip()
            row = self._web_device(conn, user, device_id)
            row["directory_revision"] = row.get("directory_revision", 0)
            try:
                ticket = self.web_gateway.create_session(user["id"], device_id, row["device_uuid"], row)
            except WebGatewayError as exc:
                raise ApiError(403 if "授权" in str(exc) else 503, str(exc)) from exc
            return json_response(ticket, 201)
        finally:
            conn.close()

    def web_session_relay(self, req: Request, session_id: str) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            try:
                return json_response(self.web_gateway.relay_ticket(user["id"], session_id))
            except WebGatewayError as exc:
                raise ApiError(403 if "无权" in str(exc) else 503, str(exc)) from exc
        finally:
            conn.close()

    def web_session_delete(self, req: Request, session_id: str) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            try:
                self.web_gateway.delete(user["id"], session_id)
            except WebGatewayError as exc:
                raise ApiError(403 if "无权" in str(exc) else 404, str(exc)) from exc
            return json_response({})
        finally:
            conn.close()

    def current_user(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            return json_response(self._user_payload(user))
        finally:
            conn.close()

    def logout(self, req: Request) -> Response:
        header = req.headers.get("authorization", "")
        if header.lower().startswith("bearer "):
            token = header[7:].strip()
            if token:
                conn = self._db()
                try:
                    conn.execute(
                        "DELETE FROM sessions WHERE token_hash = ?",
                        (security.token_hash(token),),
                    )
                    conn.commit()
                finally:
                    conn.close()
        return json_response({})

    # ------------------------------------------------------------------ address book (client compatible)

    @staticmethod
    def _address_book_data(raw: str) -> str:
        # Keep the legacy envelope, but never persist or return peer credentials.
        try:
            book = json.loads(raw)
        except (ValueError, RecursionError):
            raise ApiError(400, "地址簿数据格式错误")
        if not isinstance(book, dict) or not isinstance(book.get("peers"), list):
            raise ApiError(400, "地址簿数据格式错误")
        peers = []
        for peer in book["peers"]:
            if not isinstance(peer, dict):
                raise ApiError(400, "地址簿设备格式错误")
            device_id = peer.get("id")
            alias = peer.get("alias", "")
            if type(device_id) not in (str, int) or not str(device_id).strip() or not isinstance(alias, str):
                raise ApiError(400, "地址簿设备格式错误")
            peers.append({"id": str(device_id).strip(), "alias": alias})
        return json.dumps({"peers": peers, "tags": [], "tag_colors": "{}"}, ensure_ascii=False, separators=(",", ":"))

    @staticmethod
    def _book_etag(data: Optional[str]) -> str:
        return '"' + hashlib.sha256((data or "").encode("utf-8")).hexdigest() + '"'

    def _book_for(self, conn, user_id: int) -> Optional[str]:
        row = conn.execute("SELECT data FROM address_books WHERE user_id = ?", (user_id,)).fetchone()
        return self._address_book_data(row["data"]) if row and row["data"] else None

    def ab_get(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            data = self._book_for(conn, user["id"])
            response = json_response({"data": data, "licensed_devices": 0} if data else None)
            response.headers["ETag"] = self._book_etag(data)
            return response
        finally:
            conn.close()

    def ab_set(self, req: Request) -> Response:
        body = self._json(req)
        if "data" not in body:
            raise ApiError(400, "缺少地址簿数据")
        data = body.get("data")
        if data is not None:
            if not isinstance(data, str):
                data = json.dumps(data, ensure_ascii=False)
            if len(data.encode("utf-8")) > 2 * 1024 * 1024:
                raise ApiError(413, "地址簿数据过大")
            data = self._address_book_data(data)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            conn.execute("BEGIN IMMEDIATE")
            expected = req.headers.get("if-match")
            if expected is not None and expected != self._book_etag(self._book_for(conn, user["id"])):
                raise ApiError(412, "地址簿已在其他设备更新，请刷新后重试")
            now = db.now_ts()
            if data is None or data == "":
                conn.execute("DELETE FROM address_books WHERE user_id = ?", (user["id"],))
            else:
                conn.execute(
                    "INSERT INTO address_books(user_id, data, updated_at) VALUES(?,?,?)"
                    " ON CONFLICT(user_id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at",
                    (user["id"], data, now),
                )
            # Older clients only write the book. Remove stale assignments and ciphertext atomically.
            vault = self._vault_for(conn, user["id"])
            grouping = self._groups_for(conn, user["id"])
            ids = self._book_ids(data) if vault or grouping["groups"] else set()
            if grouping["groups"]:
                groups = {name: [peer for peer in peers if peer in ids]
                          for name, peers in grouping["groups"].items()}
                if groups != grouping["groups"]:
                    self._write_groups(conn, user["id"], grouping["revision"] + 1, groups)
            if vault:
                entries = vault["vault"]["entries"]
                if entries.keys() - ids:
                    vault["vault"]["entries"] = {key: value for key, value in entries.items() if key in ids}
                    self._write_vault(conn, user["id"], vault["vault"])
            conn.commit()
            response = json_response({"ok": True})
            response.headers["ETag"] = self._book_etag(data)
            return response
        finally:
            conn.close()

    @staticmethod
    def _book_ids(data: Optional[str]) -> set[str]:
        return {peer["id"] for peer in json.loads(data)["peers"]} if data else set()

    @staticmethod
    def _groups_for(conn, user_id: int) -> Dict[str, Any]:
        row = conn.execute(
            "SELECT revision, data FROM address_book_groups WHERE user_id = ?", (user_id,)
        ).fetchone()
        if not row:
            return {"revision": 0, "groups": {}}
        return {"revision": row["revision"], "groups": json.loads(row["data"])}

    @staticmethod
    def _write_groups(conn, user_id: int, revision: int, groups: Dict[str, List[str]]) -> None:
        conn.execute(
            "INSERT INTO address_book_groups(user_id, revision, data) VALUES(?,?,?)"
            " ON CONFLICT(user_id) DO UPDATE SET revision = excluded.revision, data = excluded.data",
            (user_id, revision, json.dumps(groups, ensure_ascii=False, separators=(",", ":"))),
        )

    def groups_get(self, req: Request) -> Response:
        conn = self._db()
        try:
            user_id = self._auth(conn, req)["id"]
            return json_response(self._groups_for(conn, user_id))
        finally:
            conn.close()

    def groups_set(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user_id = self._auth(conn, req)["id"]
            revision = body.get("revision")
            groups = body.get("groups")
            if (set(body) != {"revision", "groups"} or type(revision) is not int or revision < 0
                    or not isinstance(groups, dict)):
                raise ApiError(400, "分组数据或版本格式错误")
            names = {"全部设备", "未分组"}
            assigned = set()
            for name, peers in groups.items():
                if (not 1 <= len(name) <= 32 or name.strip() != name or name.lower() in names
                        or re.search(r"^\ufeff|\ufeff$|[\ud800-\udfff]", name) or not isinstance(peers, list)):
                    raise ApiError(400, "分组名称或设备列表格式错误")
                names.add(name.lower())
                for peer in peers:
                    if not isinstance(peer, str) or not peer or peer in assigned:
                        raise ApiError(400, "分组设备格式错误或重复分配")
                    assigned.add(peer)
            conn.execute("BEGIN IMMEDIATE")
            if revision != self._groups_for(conn, user_id)["revision"]:
                raise ApiError(409, "其他设备已更新分组，请刷新后重试")
            if assigned - self._book_ids(self._book_for(conn, user_id)):
                raise ApiError(409, "地址簿已更改，请刷新后重试")
            self._write_groups(conn, user_id, revision + 1, groups)
            conn.commit()
            return json_response({"revision": revision + 1, "groups": groups})
        finally:
            conn.close()

    @staticmethod
    def _vault_for(conn, user_id: int) -> Optional[Dict[str, Any]]:
        row = conn.execute(
            "SELECT revision, vault FROM address_book_vaults WHERE user_id = ?", (user_id,)
        ).fetchone()
        return {"revision": row["revision"], "vault": json.loads(row["vault"])} if row else None

    @staticmethod
    def _validate_vault(vault: Any, ids: set[str]) -> None:
        def field_size(value: Any) -> int:
            if not isinstance(value, str):
                return 0
            try:
                return len(base64.b64decode(value, validate=True))
            except ValueError:
                return 0

        if (not isinstance(vault, dict) or set(vault) != {"version", "salt", "check", "entries"}
                or type(vault["version"]) is not int or vault["version"] != 1
                or field_size(vault["salt"]) != 16 or field_size(vault["check"]) != 48
                or not isinstance(vault["entries"], dict)):
            raise ApiError(400, "加密同步数据格式错误")
        for device_id, ciphertext in vault["entries"].items():
            if device_id not in ids:
                raise ApiError(409, "地址簿已更改，请刷新后重试")
            # 24-byte nonce, up to 1280 UTF-16 code units encoded as UTF-8, 16-byte tag.
            if not re.fullmatch(r"[a-zA-Z0-9_-]{6,16}", device_id) or not 40 < field_size(ciphertext) <= 3880:
                raise ApiError(400, "设备密文格式错误")

    @staticmethod
    def _write_vault(conn, user_id: int, vault: Dict[str, Any]) -> str:
        revision = secrets.token_hex(16)
        conn.execute(
            "INSERT INTO address_book_vaults(user_id, revision, vault) VALUES(?,?,?)"
            " ON CONFLICT(user_id) DO UPDATE SET revision = excluded.revision, vault = excluded.vault",
            (user_id, revision, json.dumps(vault, separators=(",", ":"))),
        )
        return revision

    def vault_get(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            return json_response(self._vault_for(conn, user["id"]) or {"revision": None, "vault": None})
        finally:
            conn.close()

    def vault_set(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user_id = self._auth(conn, req)["id"]
            if set(body) != {"revision", "vault"}:
                raise ApiError(400, "缺少同步版本或加密数据")
            conn.execute("BEGIN IMMEDIATE")
            current = self._vault_for(conn, user_id)
            if body["revision"] != (current["revision"] if current else None):
                raise ApiError(409, "其他设备已更新密码，请刷新后重试")
            vault = body["vault"]
            if vault is None:
                conn.execute("DELETE FROM address_book_vaults WHERE user_id = ?", (user_id,))
                revision = None
            else:
                self._validate_vault(vault, self._book_ids(self._book_for(conn, user_id)))
                if current and (vault["salt"], vault["check"]) != (current["vault"]["salt"], current["vault"]["check"]):
                    raise ApiError(409, "同步口令已更改，请重新解锁")
                revision = self._write_vault(conn, user_id, vault)
            conn.commit()
            return json_response({"ok": True, "revision": revision})
        finally:
            conn.close()

    # ------------------------------------------------------------------ device reporting (GUI reporter, Bearer)

    def sysinfo(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            device_id = str(body.get("id") or "").strip()
            device_uuid = str(body.get("uuid") or "").strip()
            if not device_id or not device_uuid:
                raise ApiError(400, "缺少设备 ID 或 UUID")
            if len(device_id) > 128 or len(device_uuid) > 256:
                raise ApiError(400, "设备信息格式错误")
            now = db.now_ts()
            fields = {
                k: self._to_text(body.get(k))
                for k in ("hostname", "os", "version", "cpu", "memory")
            }
            row = conn.execute(
                "SELECT id FROM devices WHERE user_id = ? AND id = ?", (user["id"], device_id)
            ).fetchone()
            if row is None:
                conn.execute(
                    "INSERT INTO devices(user_id, id, uuid, device_ref, source_ip, hostname, os, version, cpu, memory,"
                    " last_seen, last_sysinfo, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        user["id"], device_id, device_uuid, self._device_ref(), req.client_ip,
                        fields["hostname"], fields["os"],
                        fields["version"], fields["cpu"], fields["memory"], now, now, now, now,
                    ),
                )
                device = conn.execute(
                    "SELECT device_ref FROM devices WHERE user_id = ? AND id = ?",
                    (user["id"], device_id),
                ).fetchone()
                self._record_device_event(conn, device["device_ref"], "register", device_id=device_id,
                                          source_ip=req.client_ip)
            else:
                conn.execute(
                    "UPDATE devices SET uuid = ?, hostname = ?, os = ?, version = ?, cpu = ?,"
                    " memory = ?, source_ip = ?, last_seen = ?, last_sysinfo = ?, updated_at = ?"
                    " WHERE user_id = ? AND id = ?",
                    (
                        device_uuid, fields["hostname"], fields["os"], fields["version"],
                        fields["cpu"], fields["memory"], req.client_ip, now, now, now, user["id"], device_id,
                    ),
                )
            conn.commit()
            return text_response("SYSINFO_UPDATED")
        finally:
            conn.close()

    def heartbeat(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            device_id = str(body.get("id") or "").strip()
            device_uuid = str(body.get("uuid") or "").strip()
            if not device_id:
                raise ApiError(400, "缺少设备 ID")
            if len(device_id) > 128:
                raise ApiError(400, "设备 ID 格式错误")
            conns = body.get("conns")
            conn_count = len(conns) if isinstance(conns, list) else 0
            now = db.now_ts()
            row = conn.execute(
                "SELECT id FROM devices WHERE user_id = ? AND id = ?", (user["id"], device_id)
            ).fetchone()
            if row is None:
                conn.execute(
                    "INSERT INTO devices(user_id, id, uuid, device_ref, source_ip, conns, last_seen, created_at, updated_at)"
                    " VALUES(?,?,?,?,?,?,?,?,?)",
                    (user["id"], device_id, device_uuid[:256], self._device_ref(), req.client_ip,
                     conn_count, now, now, now),
                )
                device = conn.execute(
                    "SELECT device_ref FROM devices WHERE user_id = ? AND id = ?",
                    (user["id"], device_id),
                ).fetchone()
                self._record_device_event(conn, device["device_ref"], "register", device_id=device_id,
                                          source_ip=req.client_ip)
            else:
                conn.execute(
                    "UPDATE devices SET last_seen = ?, conns = ?,"
                    " uuid = CASE WHEN ? != '' THEN ? ELSE uuid END, source_ip = ?, updated_at = ?"
                    " WHERE user_id = ? AND id = ?",
                    (now, conn_count, device_uuid[:256], device_uuid[:256], req.client_ip, now,
                     user["id"], device_id),
                )
            conn.commit()
            response: Dict[str, Any] = {}
            if device_uuid:
                invitation = self.web_gateway.take_invitation(user["id"], device_id, device_uuid)
                if invitation is not None:
                    response["web_invitation"] = invitation
            return json_response(response)
        finally:
            conn.close()

    def devices_deploy(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._auth(conn, req)
            # Only hbbs can confirm deployment. An OK also makes the client persist a requested ID.
            return json_response({"result": "NOT_ENABLED"})
        finally:
            conn.close()

    def devices_status(self, req: Request) -> Response:
        """Return the authenticated account's policy for one registered device.

        The client uses this endpoint as a confirmation of the local device
        registration.  Looking up by both account, ID and UUID prevents one
        account from probing another account's device policy and prevents a
        renamed/replaced device from inheriting an old policy.
        """
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            device_id = str(body.get("id") or "").strip()
            device_uuid = str(body.get("uuid") or "").strip()
            if not device_id or not device_uuid:
                raise ApiError(400, "缺少设备 ID 或 UUID")
            if (len(device_id) > 128 or len(device_uuid) > 256 or
                    any(ch.isspace() or ord(ch) < 0x20 for ch in device_id + device_uuid)):
                raise ApiError(400, "设备信息格式错误")
            row = conn.execute(
                "SELECT id, uuid, policy, hbbs_enforced FROM devices "
                "WHERE user_id = ? AND id = ? AND uuid = ?",
                (user["id"], device_id, device_uuid),
            ).fetchone()
            if row is None:
                raise ApiError(404, "设备未登记")
            policy = (row["policy"] or "active").strip().lower()
            status = policy if policy in {"active", "frozen", "banned"} else "unknown"
            return json_response({
                "device_id": row["id"],
                "uuid": row["uuid"],
                "status": status,
                "hbbs_enforced": bool(row["hbbs_enforced"]),
                "server_time": db.now_ts(),
            })
        finally:
            conn.close()

    # ------------------------------------------------------------------ registration

    def register_send_code(self, req: Request) -> Response:
        body = self._json(req)
        client = req.path == "/api/client/register/send_code"
        if client and (set(body) != {"email"} or not isinstance(body["email"], str)):
            raise ApiError(400, "邮箱参数错误")
        email = normalize_email(body.get("email"))
        self._validate_register_email(email)
        if not client and turnstile.turnstile_required(self.cfg):
            if not turnstile.verify_turnstile(self.cfg, self._turnstile_token(body), req.client_ip):
                raise ApiError(400, "人机验证失败，请刷新后重试")
        conn = self._db()
        try:
            # Serialize cooldown checks with issuing the code across both registration forms.
            conn.execute("BEGIN IMMEDIATE")
            if db.user_by_email(conn, email) is not None:
                raise ApiError(409, "该邮箱已注册，请直接登录")
            now = db.now_ts()
            last = conn.execute(
                "SELECT created_at FROM email_codes WHERE email = ? AND purpose IN ('register','client-register')"
                " ORDER BY id DESC LIMIT 1",
                (email,),
            ).fetchone()
            cooldown = self.cfg.email_code_cooldown
            if last is not None and now - last["created_at"] < cooldown:
                wait = cooldown - (now - last["created_at"])
                raise ApiError(429, f"发送过于频繁，请 {wait} 秒后再试")
            ip_count = conn.execute(
                "SELECT COUNT(*) AS c FROM email_codes WHERE ip = ? AND created_at > ?",
                (req.client_ip, now - 3600),
            ).fetchone()["c"]
            if ip_count >= 30:
                raise ApiError(429, "请求过于频繁，请稍后再试")
            code = security.new_email_code()
            salt = secrets.token_hex(8)
            conn.execute(
                "UPDATE email_codes SET consumed = 1 WHERE email = ?"
                " AND purpose IN ('register','client-register') AND consumed = 0",
                (email,),
            )
            conn.execute(
                "INSERT INTO email_codes(email, purpose, salt, code_hash, expires_at, ip, created_at)"
                " VALUES(?,?,?,?,?,?,?)",
                (
                    email, "client-register" if client else "register", salt, security.hash_email_code(salt, email, code),
                    now + self.cfg.email_code_ttl, req.client_ip, now,
                ),
            )
            conn.commit()
        finally:
            conn.close()
        try:
            mailer.send_register_code(self.cfg, email, code)
        except mailer.MailError:
            raise ApiError(503, "验证码邮件发送失败，请稍后重试")
        payload: Dict[str, Any] = {"ok": True, "expires_in": self.cfg.email_code_ttl}
        if not client and self.cfg.dev_mode and not mailer.smtp_configured(self.cfg):
            payload["dev_code"] = code
        return json_response(payload)

    def register(self, req: Request) -> Response:
        body = self._json(req)
        client = req.path == "/api/client/register"
        if client and (set(body) != {"email", "code", "password", "invite_code"}
                       or any(not isinstance(value, str) for value in body.values())):
            raise ApiError(400, "注册参数错误")
        email = normalize_email(body.get("email"))
        code = str(body.get("code") or "").strip()
        password = str(body.get("password") or "")
        invite_code = str(body.get("invite_code") or "").strip().upper()
        username_in = str(body.get("username") or "").strip()
        self._validate_register_email(email)
        if not code:
            raise ApiError(400, "请输入邮箱验证码")
        if len(password) < self.cfg.password_min_length:
            raise ApiError(400, f"密码长度至少 {self.cfg.password_min_length} 位")
        if len(password) > 128:
            raise ApiError(400, "密码过长")
        if not invite_code:
            raise ApiError(400, "请输入邀请码")
        if username_in and not USERNAME_RE.match(username_in):
            raise ApiError(400, "用户名仅支持 3–20 位字母、数字、下划线、点或短横线")

        conn = self._db()
        try:
            if db.user_by_email(conn, email) is not None:
                raise ApiError(409, "该邮箱已注册，请直接登录")
            now = db.now_ts()
            code_row = conn.execute(
                "SELECT * FROM email_codes WHERE email = ? AND purpose = ? AND consumed = 0"
                " ORDER BY id DESC LIMIT 1",
                (email, "client-register" if client else "register"),
            ).fetchone()
            if code_row is None:
                raise ApiError(400, "请先获取邮箱验证码")
            if code_row["expires_at"] < now:
                raise ApiError(400, "验证码已过期，请重新获取")
            if code_row["attempts"] >= self.cfg.email_code_max_attempts:
                raise ApiError(400, "验证码错误次数过多，请重新获取")
            calc = security.hash_email_code(code_row["salt"], email, code)
            if not hmac.compare_digest(calc, code_row["code_hash"]):
                conn.execute(
                    "UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?", (code_row["id"],)
                )
                conn.commit()
                remaining = self.cfg.email_code_max_attempts - (code_row["attempts"] + 1)
                suffix = f"，还可重试 {remaining} 次" if remaining > 0 else "，请重新获取"
                raise ApiError(400, f"验证码不正确{suffix}")

            if not client and turnstile.turnstile_required(self.cfg):
                if not turnstile.verify_turnstile(self.cfg, self._turnstile_token(body), req.client_ip):
                    raise ApiError(400, "人机验证失败，请刷新后重试")

            invite = conn.execute(
                "SELECT * FROM invite_codes WHERE code = ? COLLATE NOCASE", (invite_code,)
            ).fetchone()
            if (
                invite is None
                or invite["disabled"]
                or invite["used_count"] >= invite["max_uses"]
                or (invite["expires_at"] is not None and invite["expires_at"] <= now)
            ):
                raise ApiError(400, "邀请码无效、已停用或已用完")

            if username_in:
                clash = conn.execute(
                    "SELECT id FROM users WHERE username = ? COLLATE NOCASE OR email = ? COLLATE NOCASE",
                    (username_in, username_in),
                ).fetchone()
                if clash is not None:
                    raise ApiError(409, "用户名已被占用")
                username = username_in
            else:
                username = self._derive_username(conn, email)

            password_hash = security.hash_password(password)
            try:
                conn.execute("BEGIN IMMEDIATE")
                now = db.now_ts()
                cur = conn.execute(
                    "UPDATE invite_codes SET used_count = used_count + 1"
                    " WHERE code = ? COLLATE NOCASE AND disabled = 0 AND used_count < max_uses"
                    " AND (expires_at IS NULL OR expires_at > ?)",
                    (invite_code, now),
                )
                if cur.rowcount != 1:
                    raise ApiError(400, "邀请码无效、已停用或已用完")
                cur = conn.execute(
                    "UPDATE email_codes SET consumed = 1 WHERE id = ? AND consumed = 0"
                    " AND expires_at > ? AND attempts < ?",
                    (code_row["id"], now, self.cfg.email_code_max_attempts),
                )
                if cur.rowcount != 1:
                    raise ApiError(400, "验证码已被使用，请重新获取")
                cur = conn.execute(
                    "INSERT INTO users(username, email, password_hash, status, is_admin, created_at, updated_at)"
                    " VALUES(?,?,?,?,?,?,?)",
                    (username, email, password_hash, 1, 0, now, now),
                )
                new_user_id = cur.lastrowid
                conn.execute(
                    "INSERT INTO invite_redemptions(code, user_id, redeemed_at) VALUES(?,?,?)",
                    (invite["code"], new_user_id, now),
                )
                conn.commit()
            except Exception:
                conn.rollback()
                raise
            new_user = conn.execute("SELECT * FROM users WHERE id = ?", (new_user_id,)).fetchone()
            return json_response({"ok": True, "user": self._user_payload(new_user)}, 201)
        finally:
            conn.close()

    # ------------------------------------------------------------------ console (authenticated)

    def console_devices(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            rows = conn.execute(
                "SELECT * FROM devices WHERE user_id = ?"
                " ORDER BY (last_seen IS NULL), last_seen DESC, id ASC",
                (user["id"],),
            ).fetchall()
            now = db.now_ts()
            devices = [self._device_json(r, now) for r in self._dedupe_device_rows(rows)]
            return json_response({"devices": devices, "server_time": now, "deduplicated": True})
        finally:
            conn.close()

    def account_profile(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            updates: Dict[str, Any] = {}
            if "display_name" in body:
                display_name = str(body.get("display_name") or "").strip()
                if len(display_name) > 40:
                    raise ApiError(400, "昵称最长 40 个字符")
                updates["display_name"] = display_name
            if "avatar" in body:
                avatar = str(body.get("avatar") or "").strip()
                if avatar and not re.match(r"^https?://", avatar):
                    raise ApiError(400, "头像链接必须以 http:// 或 https:// 开头")
                if len(avatar) > 500:
                    raise ApiError(400, "头像链接过长")
                updates["avatar"] = avatar
            if updates:
                sets = ", ".join(f"{key} = ?" for key in updates)
                conn.execute(
                    f"UPDATE users SET {sets}, updated_at = ? WHERE id = ?",
                    (*updates.values(), db.now_ts(), user["id"]),
                )
                conn.commit()
            fresh = conn.execute("SELECT * FROM users WHERE id = ?", (user["id"],)).fetchone()
            return json_response({"ok": True, "user": self._user_payload(fresh)})
        finally:
            conn.close()

    def account_password(self, req: Request) -> Response:
        body = self._json(req)
        old_password = str(body.get("old_password") or "")
        new_password = str(body.get("new_password") or "")
        if not old_password or not new_password:
            raise ApiError(400, "请填写当前密码和新密码")
        if len(new_password) < self.cfg.password_min_length:
            raise ApiError(400, f"新密码长度至少 {self.cfg.password_min_length} 位")
        if len(new_password) > 128:
            raise ApiError(400, "新密码过长")
        if new_password == old_password:
            raise ApiError(400, "新密码不能与当前密码相同")
        conn = self._db()
        try:
            user = self._auth(conn, req)
            if not security.verify_password(
                old_password, user["password_hash"], user["password_scheme"], user["legacy_salt"]
            ):
                raise ApiError(400, "当前密码不正确")
            now = db.now_ts()
            conn.execute(
                "UPDATE users SET password_hash = ?, password_scheme = 'pbkdf2_sha256',"
                " legacy_salt = '', updated_at = ? WHERE id = ?",
                (security.hash_password(new_password), now, user["id"]),
            )
            conn.execute(
                "DELETE FROM sessions WHERE user_id = ? AND token_hash != ?",
                (user["id"], user["session_token_hash"]),
            )
            conn.commit()
            return json_response({"ok": True})
        finally:
            conn.close()

    def account_invite_codes(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            now = db.now_ts()
            rows = conn.execute(
                "SELECT * FROM invite_codes WHERE owner_user_id = ? ORDER BY created_at DESC",
                (user["id"],),
            ).fetchall()
            return json_response({"codes": [self._invite_json(r, now) for r in rows]})
        finally:
            conn.close()

    def account_invite(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            now = db.now_ts()
            row = conn.execute(
                "SELECT * FROM invite_codes WHERE owner_user_id = ? AND disabled = 0 "
                "AND (expires_at IS NULL OR expires_at > ?) ORDER BY created_at DESC LIMIT 1",
                (user["id"], now),
            ).fetchone()
            if row is None:
                return json_response({"code": None, "link": None, "invited_count": 0,
                                      "earned_points": None, "usage_seconds": None,
                                      "reward_status": "unknown"})
            payload = self._invite_json(row, now)
            return json_response({
                "code": row["code"],
                "link": f"{self.cfg.public_url}/register?invite={urllib.parse.quote(row['code'])}",
                "invited_count": row["used_count"],
                "earned_points": None,
                "usage_seconds": None,
                "reward_status": "unknown",
                "max_uses": row["max_uses"],
                "expires_at": row["expires_at"],
                "detail": payload,
            })
        finally:
            conn.close()

    def account_invite_reset(self, req: Request) -> Response:
        body = self._json(req)
        conn = self._db()
        try:
            user = self._auth(conn, req)
            now = db.now_ts()
            conn.execute("UPDATE invite_codes SET disabled = 1 WHERE owner_user_id = ?", (user["id"],))
            for _ in range(20):
                code = security.new_invite_code()
                try:
                    conn.execute(
                        "INSERT INTO invite_codes(code, owner_user_id, created_by, note, max_uses, created_at) "
                        "VALUES(?,?,?,?,?,?)",
                        (code, user["id"], user["id"], "个人邀请码", 1, now),
                    )
                    break
                except Exception:
                    continue
            else:
                raise ApiError(503, "暂时无法生成邀请码")
            conn.commit()
            return json_response({
                "ok": True,
                "request_id": body.get("request_id", ""),
                "code": code,
                "link": f"{self.cfg.public_url}/register?invite={urllib.parse.quote(code)}",
                "invited_count": 0,
                "earned_points": None,
                "reward_status": "unknown",
            }, 201)
        finally:
            conn.close()

    # ------------------------------------------------------------------ admin

    def admin_users(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            rows = conn.execute("SELECT u.* FROM users u ORDER BY u.id ASC").fetchall()
            device_rows = conn.execute("SELECT * FROM devices").fetchall()
            deduped = self._dedupe_device_rows(device_rows)
            by_user = {}
            for device in deduped:
                entry = by_user.setdefault(device["user_id"], [])
                entry.append(device)
            now = db.now_ts()
            users = [
                {
                    "id": r["id"],
                    "username": r["username"],
                    "email": r["email"],
                    "display_name": r["display_name"],
                    "avatar": r["avatar"],
                    "status": r["status"],
                    "is_admin": bool(r["is_admin"]),
                    "created_at": r["created_at"],
                    "device_count": len(by_user.get(r["id"], [])),
                    "last_seen": max((d["last_seen"] for d in by_user.get(r["id"], []) if d["last_seen"] is not None), default=None),
                    "online": bool(max((d["last_seen"] for d in by_user.get(r["id"], []) if d["last_seen"] is not None), default=0)
                                  and now - max((d["last_seen"] for d in by_user.get(r["id"], []) if d["last_seen"] is not None), default=0) <= self.cfg.online_window),
                }
                for r in rows
            ]
            return json_response({"users": users, "server_time": now})
        finally:
            conn.close()

    def admin_user_create(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            body = self._json(req)
            email = normalize_email(body.get("email"))
            password = body.get("password")
            is_admin = body.get("is_admin", False)
            self._validate_register_email(email)
            if not isinstance(password, str) or not password:
                raise ApiError(400, "请输入密码")
            if len(password) < self.cfg.password_min_length:
                raise ApiError(400, f"密码长度至少 {self.cfg.password_min_length} 位")
            if len(password) > 128:
                raise ApiError(400, "密码过长")
            if not isinstance(is_admin, bool):
                raise ApiError(400, "管理员选项无效")

            password_hash = security.hash_password(password)
            with conn:
                conn.execute("BEGIN IMMEDIATE")
                if db.user_by_identifier(conn, email) is not None:
                    raise ApiError(409, "该邮箱已被使用")
                username = self._derive_username(conn, email)
                now = db.now_ts()
                cur = conn.execute(
                    "INSERT INTO users(username, email, password_hash, is_admin, created_at, updated_at)"
                    " VALUES(?,?,?,?,?,?)",
                    (username, email, password_hash, is_admin, now, now),
                )
                user = conn.execute("SELECT * FROM users WHERE id = ?", (cur.lastrowid,)).fetchone()
            return json_response({"ok": True, "user": self._user_payload(user)}, 201)
        finally:
            conn.close()

    def _load_target_user(self, conn, user_id: str):
        try:
            uid = int(user_id)
        except (TypeError, ValueError):
            raise ApiError(400, "用户不存在")
        target = conn.execute("SELECT * FROM users WHERE id = ?", (uid,)).fetchone()
        if target is None:
            raise ApiError(404, "用户不存在")
        return target

    def admin_user_status(self, req: Request, user_id: str) -> Response:
        body = self._json(req)
        status = body.get("status")
        if status not in (0, 1):
            raise ApiError(400, "状态值无效")
        conn = self._db()
        try:
            admin = self._require_admin(conn, req)
            target = self._load_target_user(conn, user_id)
            if target["id"] == admin["id"] and status == 0:
                raise ApiError(400, "不能禁用当前登录的管理员账号")
            conn.execute(
                "UPDATE users SET status = ?, updated_at = ? WHERE id = ?",
                (status, db.now_ts(), target["id"]),
            )
            if status == 0:
                conn.execute("DELETE FROM sessions WHERE user_id = ?", (target["id"],))
            conn.commit()
            return json_response({"ok": True})
        finally:
            conn.close()

    def admin_user_password(self, req: Request, user_id: str) -> Response:
        body = self._json(req)
        password = str(body.get("password") or "")
        if len(password) < self.cfg.password_min_length:
            raise ApiError(400, f"密码长度至少 {self.cfg.password_min_length} 位")
        if len(password) > 128:
            raise ApiError(400, "密码过长")
        conn = self._db()
        try:
            self._require_admin(conn, req)
            target = self._load_target_user(conn, user_id)
            conn.execute(
                "UPDATE users SET password_hash = ?, password_scheme = 'pbkdf2_sha256',"
                " legacy_salt = '', updated_at = ? WHERE id = ?",
                (security.hash_password(password), db.now_ts(), target["id"]),
            )
            conn.execute("DELETE FROM sessions WHERE user_id = ?", (target["id"],))
            conn.commit()
            return json_response({"ok": True})
        finally:
            conn.close()

    def admin_user_admin(self, req: Request, user_id: str) -> Response:
        body = self._json(req)
        is_admin = body.get("is_admin")
        if not isinstance(is_admin, bool):
            raise ApiError(400, "参数无效")
        conn = self._db()
        try:
            admin = self._require_admin(conn, req)
            target = self._load_target_user(conn, user_id)
            if target["id"] == admin["id"] and not is_admin:
                raise ApiError(400, "不能取消自己的管理员权限")
            if not is_admin:
                admins = conn.execute(
                    "SELECT COUNT(*) AS c FROM users WHERE is_admin = 1 AND status != 0"
                ).fetchone()["c"]
                if admins <= 1:
                    raise ApiError(400, "至少需要保留一名管理员")
            conn.execute(
                "UPDATE users SET is_admin = ?, updated_at = ? WHERE id = ?",
                (1 if is_admin else 0, db.now_ts(), target["id"]),
            )
            conn.commit()
            return json_response({"ok": True})
        finally:
            conn.close()

    def admin_devices(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            rows = conn.execute(
                "SELECT d.*, u.username, u.email, u.display_name"
                " FROM devices d JOIN users u ON u.id = d.user_id"
                " ORDER BY (d.last_seen IS NULL), d.last_seen DESC, d.id ASC"
            ).fetchall()
            now = db.now_ts()
            devices = []
            for r in self._dedupe_device_rows(rows):
                owner = {
                    "user_id": r["user_id"],
                    "username": r["username"],
                    "email": r["email"],
                    "display_name": r["display_name"],
                }
                devices.append(self._device_json(r, now, owner))
            return json_response({"devices": devices, "server_time": now})
        finally:
            conn.close()

    def _admin_device_row(self, conn, device_ref: str):
        return conn.execute(
            "SELECT d.*, u.username, u.email, u.display_name FROM devices d"
            " JOIN users u ON u.id = d.user_id WHERE d.device_ref = ?",
            (device_ref,),
        ).fetchone()

    def admin_device_history(self, req: Request, device_ref: str) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            if self._admin_device_row(conn, device_ref) is None:
                raise ApiError(404, "设备不存在")
            rows = conn.execute(
                "SELECT event, old_id, device_id AS id, source_ip, result, at"
                " FROM device_events WHERE device_ref = ? ORDER BY at DESC, rowid DESC",
                (device_ref,),
            ).fetchall()
            return json_response({"events": [dict(row) for row in rows]})
        finally:
            conn.close()

    def admin_device_action(self, req: Request, device_ref: str, action: str) -> Response:
        body = self._json(req)
        reason = str(body.get("reason") or "").strip()
        request_id = str(body.get("request_id") or "").strip()
        revision = body.get("revision")
        if not reason or len(reason) > 160 or not request_id or len(request_id) > 128:
            raise ApiError(400, "操作原因或请求编号无效")
        if type(revision) is not int or revision < 0:
            raise ApiError(400, "设备版本无效")
        conn = self._db()
        try:
            self._require_admin(conn, req)
            row = self._admin_device_row(conn, device_ref)
            if row is None:
                raise ApiError(404, "设备不存在")
            if row["revision"] != revision:
                raise ApiError(409, "设备状态已变化，请刷新")
            if action in {"freeze", "ban", "unfreeze", "unban"}:
                policy = {"freeze": "frozen", "ban": "banned",
                          "unfreeze": "active", "unban": "active"}[action]
                hbbs_enforced = 0
                new_revision = revision + 1
                conn.execute(
                    "UPDATE devices SET policy = ?, hbbs_enforced = ?, revision = ?, updated_at = ?"
                    " WHERE device_ref = ?",
                    (policy, hbbs_enforced, new_revision, db.now_ts(), device_ref),
                )
                self._record_device_event(
                    conn, device_ref, action, device_id=row["id"], source_ip=row["source_ip"],
                    result="local_policy_saved;hbbs_not_enforced",
                )
                conn.commit()
                # The local backend has no ID server. Returning false is deliberate so the
                # admin UI cannot claim that a freeze or ban took effect on hbbs.
                return json_response({
                    "device_ref": device_ref, "action": action, "request_id": request_id,
                    "state": "applied", "revision": new_revision,
                    "applied_at": db.now_ts(), "hbbs_enforced": False,
                })
            if action == "force-offline":
                self._record_device_event(
                    conn, device_ref, action, device_id=row["id"], source_ip=row["source_ip"],
                    result="queued;id_server_not_connected",
                )
                conn.commit()
                # This local console has no live ID-server/session control
                # channel. Do not clear last_seen or claim that any session
                # ended. The UI must keep the state pending/unknown until an
                # applied service receipt is returned.
                return json_response({
                    "device_ref": device_ref, "action": action, "request_id": request_id,
                    "state": "queued", "revision": revision,
                    "sessions_ended": None, "hbbs_enforced": False,
                    "result": "id_server_not_connected",
                }, 202)
            # Unbinding requires the ID server to remove the account association. Keep the
            # local row unchanged and report a queued operation until that service exists.
            return json_response({
                "device_ref": device_ref, "action": action, "request_id": request_id,
                "state": "queued", "revision": revision, "hbbs_enforced": False,
            }, 202)
        finally:
            conn.close()

    def admin_invite_codes(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            now = db.now_ts()
            rows = conn.execute(
                "SELECT i.*, u.username AS owner_username, u.email AS owner_email"
                " FROM invite_codes i LEFT JOIN users u ON u.id = i.owner_user_id"
                " ORDER BY i.created_at DESC, i.code ASC"
            ).fetchall()
            codes = []
            for r in rows:
                owner = {
                    "owner_username": r["owner_username"],
                    "owner_email": r["owner_email"],
                }
                codes.append(self._invite_json(r, now, owner))
            return json_response({"codes": codes})
        finally:
            conn.close()

    def admin_invite_create(self, req: Request) -> Response:
        body = self._json(req)
        note = str(body.get("note") or "").strip()[:100]
        try:
            max_uses = int(body.get("max_uses") or 1)
        except (TypeError, ValueError):
            raise ApiError(400, "最大使用次数无效")
        if max_uses < 1 or max_uses > 10000:
            raise ApiError(400, "最大使用次数需在 1–10000 之间")
        try:
            count = int(body.get("count") or 1)
        except (TypeError, ValueError):
            raise ApiError(400, "生成数量无效")
        if count < 1 or count > 200:
            raise ApiError(400, "一次最多生成 200 个邀请码")
        owner_user_id = body.get("owner_user_id")
        if owner_user_id in ("", None):
            owner_user_id = None
        elif not isinstance(owner_user_id, int):
            try:
                owner_user_id = int(owner_user_id)
            except (TypeError, ValueError):
                raise ApiError(400, "归属用户无效")
        expires_in_days = body.get("expires_in_days")
        expires_at = None
        if expires_in_days not in (None, ""):
            try:
                days = int(expires_in_days)
            except (TypeError, ValueError):
                raise ApiError(400, "有效期无效")
            if days < 1 or days > 3650:
                raise ApiError(400, "有效期需在 1–3650 天之间")
            expires_at = db.now_ts() + days * 86400
        conn = self._db()
        try:
            admin = self._require_admin(conn, req)
            if owner_user_id is not None:
                self._load_target_user(conn, str(owner_user_id))
            now = db.now_ts()
            created: List[str] = []
            for _ in range(count):
                for _attempt in range(20):
                    code = security.new_invite_code()
                    try:
                        conn.execute(
                            "INSERT INTO invite_codes(code, owner_user_id, created_by, note, max_uses,"
                            " expires_at, created_at) VALUES(?,?,?,?,?,?,?)",
                            (code, owner_user_id, admin["id"], note, max_uses, expires_at, now),
                        )
                        created.append(code)
                        break
                    except Exception:
                        continue
            conn.commit()
            rows = []
            for code in created:
                row = conn.execute(
                    "SELECT i.*, u.username AS owner_username, u.email AS owner_email"
                    " FROM invite_codes i LEFT JOIN users u ON u.id = i.owner_user_id WHERE i.code = ?",
                    (code,),
                ).fetchone()
                if row is not None:
                    rows.append(
                        self._invite_json(
                            row, now,
                            {"owner_username": row["owner_username"], "owner_email": row["owner_email"]},
                        )
                    )
            return json_response({"ok": True, "codes": rows}, 201)
        finally:
            conn.close()

    def admin_invite_disable(self, req: Request, code: str) -> Response:
        body = self._json(req)
        disabled = body.get("disabled")
        if not isinstance(disabled, bool):
            raise ApiError(400, "参数无效")
        conn = self._db()
        try:
            self._require_admin(conn, req)
            cur = conn.execute(
                "UPDATE invite_codes SET disabled = ? WHERE code = ? COLLATE NOCASE",
                (1 if disabled else 0, code),
            )
            if cur.rowcount == 0:
                raise ApiError(404, "邀请码不存在")
            conn.commit()
            return json_response({"ok": True})
        finally:
            conn.close()

    def admin_invite_delete(self, req: Request, code: str) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            cur = conn.execute(
                "DELETE FROM invite_codes WHERE code = ? COLLATE NOCASE", (code,)
            )
            if cur.rowcount == 0:
                raise ApiError(404, "邀请码不存在")
            conn.commit()
            return json_response({"ok": True})
        finally:
            conn.close()

    # ------------------------------------------------------------------ console operations

    @staticmethod
    def _points_balance_conn(conn, user_id: int) -> int:
        row = conn.execute(
            "SELECT COALESCE(SUM(delta), 0) AS balance FROM points_ledger WHERE user_id=?",
            (user_id,),
        ).fetchone()
        return int(row["balance"] if row else 0)

    @staticmethod
    def _default_rules() -> Dict[str, Any]:
        return {
            "points_per_gb": 100,
            "official_relay_multiplier": 2,
            "contributor_share_percent": 80,
            "public_pool_percent": 20,
            "invite_reward_points": 50,
            "invite_reward_after_seconds": 600,
            "initial_points": 100,
            "redeem_1gb_points": 100,
            "redeem_10gb_points": 800,
        }

    def _read_rules(self, conn) -> Tuple[int, Dict[str, Any]]:
        settings = dict(conn.execute(
            "SELECT key,value FROM console_settings WHERE key IN ('points_rules','points_rule_version')"
        ))
        rules = self._default_rules()
        try:
            stored = json.loads(settings.get("points_rules", "{}"))
        except (TypeError, ValueError):
            stored = {}
        if isinstance(stored, dict):
            rules.update({key: value for key, value in stored.items() if value is not None})
        try:
            version = int(settings.get("points_rule_version", 1))
        except (TypeError, ValueError):
            version = 1
        return version, rules

    def _ensure_initial_points(self, conn, user_id: int, floor: int = 100) -> int:
        """Top up a real account once so the configured welcome balance is visible."""
        current = self._points_balance_conn(conn, user_id)
        if floor == 0 or current >= floor:
            return current
        # A redeemed account may legitimately be below the welcome balance.  Do
        # not re-issue the grant on every balance/redeem request.  The welcome
        # ledger row is the durable marker that this account has already been
        # topped up.
        granted = conn.execute(
            "SELECT 1 FROM points_ledger WHERE user_id=? AND route='welcome' "
            "AND request_id='initial-grant' LIMIT 1",
            (user_id,),
        ).fetchone()
        if granted is not None:
            return current
        delta = floor - current
        now = db.now_ts()
        conn.execute(
            "INSERT INTO points_ledger(user_id,delta,balance_after,reason,route,actor_id,request_id,created_at)"
            " VALUES(?,?,?,?,?,?,?,?)",
            (user_id, delta, floor, "初始积分补足", "welcome", None,
             "initial-grant", now),
        )
        return floor

    def points_balance(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            conn.execute("BEGIN IMMEDIATE")
            version, rules = self._read_rules(conn)
            balance = self._ensure_initial_points(conn, user["id"], int(rules["initial_points"]))
            conn.commit()
            return json_response({"balance": balance,
                                  "balance_points": balance,
                                  "reserved": 0, "rule_version": version, "rules": rules,
                                  "source": "local-isolated"})
        finally:
            conn.close()

    def points_ledger(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            rows = conn.execute(
                "SELECT id AS ledger_id, delta AS points, delta, balance_after, reason, route, created_at AS at, created_at"
                " FROM points_ledger WHERE user_id=? ORDER BY created_at DESC, id DESC LIMIT 500",
                (user["id"],),
            ).fetchall()
            items = [dict(row) for row in rows]
            return json_response({"items": items, "ledger": items, "source": "local-isolated"})
        finally:
            conn.close()

    @staticmethod
    def _redeem_products(rules: Dict[str, Any]) -> List[Dict[str, Any]]:
        return [
            {
                "product_id": "relay-1gb",
                "name": "中转流量 1 GB",
                "bytes": 1_000_000_000,
                "points_cost": int(rules["redeem_1gb_points"]),
                "route": "official",
                "unit": "GB-decimal",
            },
            {
                "product_id": "relay-10gb",
                "name": "中转流量 10 GB",
                "bytes": 10_000_000_000,
                "points_cost": int(rules["redeem_10gb_points"]),
                "route": "official",
                "unit": "GB-decimal",
            },
        ]

    def points_products(self, req: Request) -> Response:
        conn = self._db()
        try:
            user = self._auth(conn, req)
            version, rules = self._read_rules(conn)
            # This repository backend is an isolated SQLite fixture. Production
            # must expose the same contract from the deployed service.
            products = self._redeem_products(rules)
            return json_response({
                "items": products,
                "products": products,
                "rule_version": version,
                "source": "local-isolated",
                "account_id": str(user["id"]),
            })
        finally:
            conn.close()

    def points_redeem(self, req: Request) -> Response:
        body = self._json(req)
        product_id = str(body.get("product_id") or "").strip()
        request_id = str(body.get("request_id") or "").strip()
        if not product_id or len(product_id) > 64:
            raise ApiError(400, "缺少兑换项目")
        if not request_id or len(request_id) > 128:
            raise ApiError(400, "缺少请求编号")
        conn = self._db()
        try:
            user = self._auth(conn, req)
            conn.execute("BEGIN IMMEDIATE")
            version, rules = self._read_rules(conn)
            products = {item["product_id"]: item for item in self._redeem_products(rules)}
            product = products.get(product_id)
            existing = conn.execute(
                "SELECT id,delta,balance_after,created_at,product_id,rule_version,reason FROM points_ledger "
                "WHERE user_id=? AND request_id=? AND route='redeem' LIMIT 1",
                (user["id"], request_id),
            ).fetchone()
            if existing is not None:
                # Before product_id was stored, only the exact receipt label identifies the product.
                if existing["product_id"] is None:
                    matches = product is not None and existing["reason"] == f"兑换{product['name']}"
                else:
                    matches = existing["product_id"] == product_id
                if not matches:
                    raise ApiError(409, "该请求编号已用于其他兑换项目或无法核实原项目")
                return json_response({
                    "ok": True, "idempotent": True, "status": "settled",
                    "receipt": {
                        "ledger_id": existing["id"], "request_id": request_id,
                        "product_id": product_id, "points": -existing["delta"],
                        "balance_points": existing["balance_after"],
                        "created_at": existing["created_at"],
                    },
                    "balance_points": existing["balance_after"],
                    "rule_version": existing["rule_version"], "source": "local-isolated",
                })
            if product is None:
                raise ApiError(404, "兑换项目不存在")
            balance = self._ensure_initial_points(conn, user["id"], int(rules["initial_points"]))
            cost = product["points_cost"]
            if balance < cost:
                raise ApiError(409, "积分不足，无法兑换")
            now = db.now_ts()
            after = balance - cost
            cur = conn.execute(
                "INSERT INTO points_ledger(user_id,delta,balance_after,reason,route,request_id,created_at,product_id,rule_version)"
                " VALUES(?,?,?,?,?,?,?,?,?)",
                (user["id"], -cost, after, f"兑换{product['name']}", "redeem", request_id, now, product_id, version),
            )
            conn.commit()
            receipt = {
                "ledger_id": cur.lastrowid, "request_id": request_id,
                "product_id": product_id, "points": cost,
                "balance_points": after, "created_at": now,
            }
            return json_response({
                "ok": True, "status": "settled", "idempotent": False,
                "receipt": receipt, "balance_points": after,
                "rule_version": version, "source": "local-isolated",
            }, 201)
        finally:
            conn.close()

    def feedback_create(self, req: Request) -> Response:
        """Store a user-confirmed, already-redacted diagnostic bundle."""
        body = self._json(req)
        payload = body.get("payload")
        if not isinstance(payload, (dict, list, str)):
            raise ApiError(400, "缺少反馈内容")
        payload_text = payload if isinstance(payload, str) else json.dumps(payload, ensure_ascii=False)
        if not payload_text.strip() or len(payload_text.encode("utf-8")) > 3 * 1024 * 1024:
            raise ApiError(413, "反馈日志超过 3 MB 限制")
        summary = str(body.get("summary") or "").strip()
        if len(summary) > 2000:
            raise ApiError(400, "反馈说明不能超过 2000 字")
        device_id = str(body.get("device_id") or "").strip()[:128]
        version = str(body.get("product_version") or "").strip()[:64]
        channel = str(body.get("channel") or "").strip()[:32]
        source = str(body.get("source") or "client").strip()[:32] or "client"
        conn = self._db()
        try:
            user = self._auth(conn, req)
            now = db.now_ts()
            cur = conn.execute(
                "INSERT INTO feedback_reports(user_id,device_id,product_version,channel,summary,payload,source,created_at)"
                " VALUES(?,?,?,?,?,?,?,?)",
                (user["id"], device_id, version, channel, summary, payload_text, source, now),
            )
            conn.commit()
            return json_response({"ok": True, "feedback_id": cur.lastrowid, "received_at": now, "source": "production"}, 201)
        finally:
            conn.close()

    def admin_feedback(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            clauses, args = [], []
            for key, column in (("device_id", "device_id"), ("version", "product_version"), ("channel", "channel")):
                value = (req.query.get(key) or [""])[0].strip()
                if value:
                    clauses.append(f"{column} LIKE ?")
                    args.append(f"%{value[:128]}%")
            for key, operator in (("from", ">="), ("to", "<=")):
                value = (req.query.get(key) or [""])[0].strip()
                if value:
                    try:
                        timestamp = int(value)
                    except ValueError:
                        raise ApiError(400, "反馈时间筛选格式错误")
                    clauses.append(f"f.created_at {operator} ?")
                    args.append(timestamp)
            rows = conn.execute(
                "SELECT f.id,f.device_id,f.product_version,f.channel,f.summary,f.source,f.created_at,u.username,u.email "
                "FROM feedback_reports f LEFT JOIN users u ON u.id=f.user_id "
                + (" WHERE " + " AND ".join(clauses) if clauses else "")
                + " ORDER BY f.created_at DESC,f.id DESC LIMIT 200", args).fetchall()
            return json_response({"items": [dict(row) for row in rows], "feedback": [dict(row) for row in rows]})
        finally:
            conn.close()

    def admin_feedback_detail(self, req: Request, feedback_id: str) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            row = conn.execute(
                "SELECT f.*,u.username,u.email FROM feedback_reports f LEFT JOIN users u ON u.id=f.user_id WHERE f.id=?",
                (int(feedback_id),),
            ).fetchone()
            if row is None:
                raise ApiError(404, "反馈不存在")
            data = dict(row)
            try:
                data["payload"] = json.loads(data["payload"])
            except (TypeError, ValueError):
                pass
            return json_response(data)
        finally:
            conn.close()

    def admin_user_points(self, req: Request, user_id: str) -> Response:
        body = self._json(req)
        delta = body.get("delta", body.get("points"))
        if type(delta) is not int or delta == 0 or abs(delta) > 10_000_000:
            raise ApiError(400, "积分调整必须是非零整数")
        reason = str(body.get("reason") or "").strip()
        request_id = str(body.get("request_id") or "").strip()
        if not reason or len(reason) > 200 or not request_id or len(request_id) > 128:
            raise ApiError(400, "请填写积分调整原因和请求编号")
        conn = self._db()
        try:
            admin = self._require_admin(conn, req)
            conn.execute("BEGIN IMMEDIATE")
            target = self._load_target_user(conn, user_id)
            existing = conn.execute(
                "SELECT id,balance_after,actor_id,delta,reason FROM points_ledger "
                "WHERE user_id=? AND route='admin' AND request_id=? LIMIT 1",
                (target["id"], request_id),
            ).fetchone()
            if existing is not None:
                if existing["actor_id"] != admin["id"] or existing["delta"] != delta or existing["reason"] != reason:
                    raise ApiError(409, "该请求编号已用于其他调账操作")
                return json_response({"ok": True, "idempotent": True, "source": "local-isolated",
                                      "ledger_id": existing["id"],
                                      "balance_points": existing["balance_after"],
                                      "request_id": request_id})
            _, rules = self._read_rules(conn)
            balance = self._ensure_initial_points(conn, target["id"], int(rules["initial_points"])) + delta
            cur = conn.execute(
                "INSERT INTO points_ledger(user_id,delta,balance_after,reason,route,actor_id,request_id,created_at)"
                " VALUES(?,?,?,?,?,?,?,?)",
                (target["id"], delta, balance, reason, "admin", admin["id"], request_id, db.now_ts()),
            )
            conn.commit()
            return json_response({"ok": True, "idempotent": False, "source": "local-isolated", "ledger_id": cur.lastrowid,
                                  "balance_points": balance, "request_id": request_id})
        finally:
            conn.close()

    def admin_points_ledger(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            rows = conn.execute(
                "SELECT p.id AS ledger_id,p.delta AS points,p.delta,p.balance_after,p.reason,p.route,p.created_at AS at,"
                " p.created_at,u.username,u.email FROM points_ledger p JOIN users u ON u.id=p.user_id"
                " ORDER BY p.created_at DESC,p.id DESC LIMIT 1000"
            ).fetchall()
            items = [dict(row) for row in rows]
            return json_response({"items": items, "ledger": items, "source": "local-isolated"})
        finally:
            conn.close()

    def admin_overview(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            now = db.now_ts()
            users = conn.execute("SELECT COUNT(*) AS n FROM users").fetchone()["n"]
            deduped = self._dedupe_device_rows(conn.execute("SELECT * FROM devices").fetchall())
            devices = len(deduped)
            online = sum(1 for row in deduped if row["last_seen"] is not None and row["last_seen"] >= now - self.cfg.online_window)
            issued = conn.execute("SELECT COALESCE(SUM(CASE WHEN delta>0 THEN delta ELSE 0 END),0) AS n FROM points_ledger").fetchone()["n"]
            reclaimed = conn.execute("SELECT COALESCE(SUM(CASE WHEN delta<0 THEN -delta ELSE 0 END),0) AS n FROM points_ledger").fetchone()["n"]
            return json_response({"server_time": now, "users": users, "devices": devices,
                                  "online_devices": online, "points_issued": issued,
                                  "points_reclaimed": reclaimed, "points_balance": issued - reclaimed})
        finally:
            conn.close()

    def admin_alerts(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            now = db.now_ts()
            alerts = []
            stale = conn.execute("SELECT COUNT(*) AS n FROM contributor_nodes WHERE enabled=1 AND (online_until IS NULL OR online_until<?)", (now,)).fetchone()["n"]
            if stale:
                alerts.append({"type": "contributor_offline", "title": "贡献节点离线", "message": f"{stale} 个已开启节点没有有效心跳", "status": "active", "at": now})
            return json_response({"items": alerts, "alerts": alerts, "server_time": now})
        finally:
            conn.close()

    def admin_rules(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            version, rules = self._read_rules(conn)
            return json_response({"rules": rules, "rule_version": version, "revision": version, "source": "local-isolated"})
        finally:
            conn.close()

    def admin_rules_update(self, req: Request) -> Response:
        body = self._json(req)
        supplied = body.get("rule_version", body.get("revision"))
        if type(supplied) is not int:
            raise ApiError(400, "缺少 rule_version")
        conn = self._db()
        try:
            self._require_admin(conn, req)
            conn.execute("BEGIN IMMEDIATE")
            current, old = self._read_rules(conn)
            if supplied != current:
                raise ApiError(409, "规则版本已变化，请刷新")
            allowed = set(self._default_rules())
            rules = {key: body[key] for key in allowed if key in body}
            merged = {**old, **rules}
            for key, value in merged.items():
                if key in ("initial_points", "redeem_1gb_points", "redeem_10gb_points") and (
                        type(value) is not int or not 0 <= value <= 2**53 - 1):
                    raise ApiError(400, "初始积分和兑换价格必须是非负安全整数")
                if type(value) not in (int, float) or not 0 <= value < float("inf"):
                    raise ApiError(400, "规则值必须是非负数字")
            next_version = current + 1
            now = db.now_ts()
            conn.execute("INSERT INTO console_settings(key,value,updated_at) VALUES('points_rules',?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at", (json.dumps(merged, ensure_ascii=False), now))
            conn.execute("INSERT INTO console_settings(key,value,updated_at) VALUES('points_rule_version',?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at", (str(next_version), now))
            conn.commit()
            return json_response({"rules": merged, "rule_version": next_version, "revision": next_version,
                                  "source": "local-isolated"})
        finally:
            conn.close()

    def admin_announcements(self, req: Request) -> Response:
        conn = self._db()
        try:
            self._require_admin(conn, req)
            rows = conn.execute("SELECT id,title,message,created_at,created_by FROM announcements WHERE published=1 ORDER BY created_at DESC,id DESC LIMIT 100").fetchall()
            return json_response({"items": [dict(row) for row in rows], "announcements": [dict(row) for row in rows]})
        finally:
            conn.close()

    def admin_announcement_create(self, req: Request) -> Response:
        body = self._json(req)
        title = str(body.get("title") or "").strip()
        message = str(body.get("message", body.get("body")) or "").strip()
        if not 1 <= len(title) <= 120 or not 1 <= len(message) <= 2000:
            raise ApiError(400, "公告标题或内容长度无效")
        conn = self._db()
        try:
            admin = self._require_admin(conn, req)
            now = db.now_ts()
            cur = conn.execute("INSERT INTO announcements(title,message,created_by,created_at) VALUES(?,?,?,?)", (title, message, admin["id"], now))
            conn.commit()
            return json_response({"ok": True, "id": cur.lastrowid, "published_at": now})
        finally:
            conn.close()
