#!/usr/bin/env python3
"""MuMuDesk account console: HTTP server (API + static frontend).

Run locally:
    python app.py --host 127.0.0.1 --port 8080

Everything is configured through environment variables / a .env file; see
web/.env.example and web/README.md.
"""

from __future__ import annotations

import argparse
import logging
import os
import re
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from mumudesk import db, security
from mumudesk.api import Api, Request, Response
from mumudesk.config import Config

log = logging.getLogger("mumudesk.app")

MIME_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".ico": "image/x-icon",
    ".webp": "image/webp",
    ".txt": "text/plain; charset=utf-8",
    ".woff2": "font/woff2",
}

SPA_PATHS = {"/", "/login", "/register", "/devices", "/ab", "/account", "/admin", "/relays", "/connections", "/contributor", "/points"}

SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "strict-origin-when-cross-origin",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
}

CSP = (
    "default-src 'self'; "
    "script-src 'self' https://challenges.cloudflare.com; "
    "frame-src https://challenges.cloudflare.com; "
    "connect-src 'self' https://challenges.cloudflare.com; "
    "style-src 'self' 'unsafe-inline'; "
    "img-src 'self' data: https:; "
    "media-src 'self' blob:; "
    "font-src 'self' data:; "
    "base-uri 'self'; form-action 'self'; frame-ancestors 'none'"
)


def _safe_join(root: str, rel: str):
    root_abs = os.path.abspath(root)
    candidate = os.path.abspath(os.path.join(root_abs, rel.lstrip("/\\")))
    try:
        if os.path.commonpath([root_abs, candidate]) != root_abs:
            return None
    except ValueError:
        return None
    return candidate


def _read_bytes(path: str) -> bytes:
    with open(path, "rb") as handle:
        return handle.read()


def _file_response(path: str, *, cache_control: str = "no-cache") -> Response | None:
    if not os.path.isfile(path):
        return None
    ext = os.path.splitext(path)[1].lower()
    ctype = MIME_TYPES.get(ext, "application/octet-stream")
    try:
        body = _read_bytes(path)
    except OSError:
        return None
    headers = {"Cache-Control": cache_control}
    if ctype.startswith("text/html"):
        headers["Content-Security-Policy"] = CSP
    return Response(status=200, body=body, content_type=ctype, headers=headers)


def static_response(cfg: Config, path: str) -> Response:
    front = os.path.abspath(cfg.frontend_dir)
    index = os.path.join(front, "index.html")
    # The remote desktop is a separate ES-module application. Keep it outside
    # the account-console bundle so a failed WebRTC adapter cannot affect login.
    remote_root = os.path.abspath(cfg.remote_dir)
    if path in ("/remote", "/remote/"):
        remote_index = os.path.join(remote_root, "index.html")
        resp = _file_response(remote_index)
        if resp is not None:
            return resp
        # Never fall through to the account-console SPA when the separate
        # remote bundle is missing.  That makes a partial deployment explicit
        # instead of presenting the console as a working remote desktop.
        return Response(
            status=503,
            body=b"Web remote bundle is not deployed",
            content_type="text/plain; charset=utf-8",
            headers={"Cache-Control": "no-store"},
        )
    elif path.startswith("/remote/"):
        remote_path = _safe_join(remote_root, path[len("/remote/"):])
        if remote_path is not None and not os.path.isdir(remote_path):
            resp = _file_response(remote_path, cache_control="no-cache")
            if resp is not None:
                return resp
        # Assets below /remote/ must never use the account-console history
        # fallback.  A missing module is a deployment error and should remain
        # observable to the browser and to the deploy smoke test.
        return Response(
            status=404,
            body=b"Web remote asset not found",
            content_type="text/plain; charset=utf-8",
            headers={"Cache-Control": "no-store"},
        )

    if path in ("/favicon.ico", "/favicon.svg"):
        icon = os.path.join(front, "assets", "icon.svg")
        resp = _file_response(icon, cache_control="public, max-age=86400")
        if resp is not None:
            return resp

    if path in SPA_PATHS:
        resp = _file_response(index)
        if resp is not None:
            return resp
        return Response(500, b"index.html missing", "text/plain; charset=utf-8")

    safe = _safe_join(front, path)
    if safe is not None:
        if os.path.isdir(safe):
            safe = None
        else:
            resp = _file_response(safe, cache_control="public, max-age=300")
            if resp is not None:
                return resp

    # SPA history fallback for extension-less client-side routes.
    if "." not in os.path.basename(path):
        resp = _file_response(index)
        if resp is not None:
            return resp
    return Response(404, b"Not found", "text/plain; charset=utf-8")


def _derive_bootstrap_username(conn, email: str) -> str:
    base = email.split("@", 1)[0]
    base = re.sub(r"[^A-Za-z0-9_.-]", "_", base).strip("._-") or "admin"
    base = base[:16]
    candidate = base
    suffix = 1
    while conn.execute(
        "SELECT 1 FROM users WHERE username = ? COLLATE NOCASE", (candidate,)
    ).fetchone():
        suffix += 1
        candidate = f"{base}{suffix}"
    return candidate


def bootstrap(cfg: Config) -> None:
    """Create the initial admin / bootstrap invite from environment variables."""
    if not cfg.bootstrap_admin_email:
        return
    email = cfg.bootstrap_admin_email.strip().lower()
    password = cfg.bootstrap_admin_password
    if len(password) < cfg.password_min_length:
        log.warning(
            "MUMUDESK_ADMIN_PASSWORD is shorter than %d characters; admin bootstrap skipped",
            cfg.password_min_length,
        )
        return
    conn = db.connect(cfg.db_path)
    try:
        now = db.now_ts()
        existing = db.user_by_email(conn, email)
        if existing is None:
            username = _derive_bootstrap_username(conn, email)
            conn.execute(
                "INSERT INTO users(username, email, password_hash, status, is_admin, created_at, updated_at)"
                " VALUES(?,?,?,?,?,?,?)",
                (username, email, security.hash_password(password), 1, 1, now, now),
            )
            log.info("bootstrap admin created: email=%s username=%s", email, username)
        elif not existing["is_admin"]:
            conn.execute("UPDATE users SET is_admin = 1, updated_at = ? WHERE id = ?", (now, existing["id"]))
            log.info("bootstrap admin promoted: email=%s", email)
        if cfg.bootstrap_invite_code:
            code = cfg.bootstrap_invite_code.strip().upper()
            if not conn.execute("SELECT 1 FROM invite_codes WHERE code = ?", (code,)).fetchone():
                admin = db.user_by_email(conn, email)
                conn.execute(
                    "INSERT INTO invite_codes(code, created_by, note, max_uses, created_at)"
                    " VALUES(?,?,?,?,?)",
                    (code, admin["id"] if admin else None, "bootstrap", 1, now),
                )
                log.info("bootstrap invite code created")
        conn.commit()
    finally:
        conn.close()


class ConsoleHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "MuMuDeskConsole/1.0"
    cfg: Config
    api: Api

    def log_message(self, fmt, *args):  # noqa: A003 - BaseHTTPRequestHandler API
        log.info("%s - %s", self.address_string(), fmt % args)

    def do_GET(self):  # noqa: N802
        self._handle()

    def do_HEAD(self):  # noqa: N802
        self._handle()

    def do_POST(self):  # noqa: N802
        self._handle()

    def do_PUT(self):  # noqa: N802
        self._handle()

    def do_PATCH(self):  # noqa: N802
        self._handle()

    def do_DELETE(self):  # noqa: N802
        self._handle()

    def do_OPTIONS(self):  # noqa: N802
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self.send_header("Allow", "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS")
        self.end_headers()

    def _read_body(self) -> bytes:
        raw = self.headers.get("Content-Length")
        if not raw:
            return b""
        try:
            length = int(raw)
        except ValueError:
            return b""
        if length <= 0:
            return b""
        if length > self.cfg.max_body_bytes + 1024:
            # Hand the API layer an oversized buffer (so it answers 413) and
            # drop the connection afterwards instead of draining arbitrarily.
            self.close_connection = True
            return self.rfile.read(self.cfg.max_body_bytes + 1024)
        return self.rfile.read(length)

    def _handle(self):
        parsed = urlsplit(self.path)
        path = parsed.path or "/"
        method = self.command
        try:
            body = self._read_body()
            if path.startswith("/api/"):
                forwarded = self.headers.get("X-Forwarded-For", "")
                client_ip = forwarded.split(",")[0].strip() if forwarded else self.client_address[0]
                headers = {k.lower(): v for k, v in self.headers.items()}
                req = Request(
                    method=method,
                    path=path,
                    query=parse_qs(parsed.query),
                    headers=headers,
                    body=body,
                    client_ip=client_ip,
                )
                resp = self.api.dispatch(req)
            elif method in ("GET", "HEAD"):
                resp = static_response(self.cfg, path)
            else:
                resp = Response(
                    status=405,
                    body=b'{"error":"Method not allowed"}',
                    content_type="application/json; charset=utf-8",
                )
            self._send(resp, head_only=(method == "HEAD"))
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _send(self, resp: Response, *, head_only: bool):
        self.send_response(resp.status)
        self.send_header("Content-Type", resp.content_type)
        self.send_header("Content-Length", str(len(resp.body)))
        for key, value in SECURITY_HEADERS.items():
            self.send_header(key, value)
        for key, value in resp.headers.items():
            self.send_header(key, value)
        self.end_headers()
        if not head_only and resp.body:
            self.wfile.write(resp.body)


def create_server(cfg: Config) -> ThreadingHTTPServer:
    api = Api(cfg)

    class BoundHandler(ConsoleHandler):
        pass

    BoundHandler.cfg = cfg
    BoundHandler.api = api
    httpd = ThreadingHTTPServer((cfg.host, cfg.port), BoundHandler)
    # main() needs the same API instance to start and stop the optional Web
    # gateway. Keep it on the server rather than reconstructing a second API.
    httpd.api = api
    httpd.daemon_threads = True
    return httpd


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="MuMuDesk account console backend")
    parser.add_argument("--host", help="bind address (default: MUMUDESK_HOST or 127.0.0.1)")
    parser.add_argument("--port", type=int, help="bind port (default: MUMUDESK_PORT or 8080)")
    parser.add_argument("--db", help="SQLite path (default: MUMUDESK_DB or web/data/mumudesk.db)")
    parser.add_argument("--frontend-dir", help="frontend directory (default: web/frontend)")
    parser.add_argument("--remote-dir", help="remote desktop static directory (default: web/remote)")
    parser.add_argument("--dev", action="store_true", help="enable dev mode (no SMTP/Turnstile needed locally)")
    parser.add_argument("--init-only", action="store_true", help="initialize DB and bootstrap admin, then exit")
    args = parser.parse_args(argv)

    cfg = Config.from_env()
    if args.host:
        cfg.host = args.host
    if args.port is not None:
        cfg.port = args.port
    if args.db:
        cfg.db_path = args.db
    if args.frontend_dir:
        cfg.frontend_dir = args.frontend_dir
    if args.remote_dir:
        cfg.remote_dir = args.remote_dir
    if args.dev:
        cfg.dev_mode = True

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    db.init_db(cfg.db_path)
    bootstrap(cfg)
    if args.init_only:
        print(f"DB initialized at {cfg.db_path}")
        return 0

    httpd = create_server(cfg)
    host, port = httpd.server_address[0], httpd.server_address[1]
    gateway = httpd.api.web_gateway
    if cfg.web_gateway_enabled:
        if gateway.start():
            log.info("MuMuDesk Web gateway listening on %s:%s", gateway.bound_host, gateway.bound_port)
        else:
            log.error("MuMuDesk Web gateway is enabled but unavailable; Web sessions fail closed")
    print(
        f"MuMuDesk console listening on http://{host}:{port} "
        f"(db={cfg.db_path}, dev_mode={cfg.dev_mode})",
        flush=True,
    )
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
        gateway.stop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
