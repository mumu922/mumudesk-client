"""Local-only contributor relay state machine.

This module is an isolated backend fixture for exercising the Windows settings
card before Lux deploys the production contributor API. It deliberately keeps
all state in the configured test SQLite database and never contacts a relay.
"""

from __future__ import annotations

import json
import secrets
from contextlib import closing

from . import db
from .api import ApiError, json_response


class ContributorRegistry:
    def __init__(self, api):
        self.api = api

    def routes(self):
        return [
            ("GET", r"/api/contributor/me", self.get),
            ("PUT", r"/api/contributor/me", self.update),
            ("POST", r"/api/contributor/self-test", self.self_test),
            ("POST", r"/api/contributor/heartbeat", self.heartbeat),
            ("POST", r"/api/contributor/stop", self.stop),
        ]

    @staticmethod
    def _schedule(body):
        value = body.get("schedule", {})
        if not isinstance(value, dict):
            raise ApiError(400, "可用时段格式无效")
        windows = value.get("windows", [])
        if not isinstance(windows, list) or len(windows) > 7:
            raise ApiError(400, "可用时段格式无效")
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"))

    def _user(self, req):
        conn = self.api._db()
        try:
            user = self.api._auth(conn, req)
            return conn, user
        except Exception:
            conn.close()
            raise

    @staticmethod
    def _row(conn, user_id):
        return conn.execute(
            "SELECT * FROM contributor_nodes WHERE user_id=?", (user_id,)
        ).fetchone()

    def _ensure(self, conn, user_id):
        row = self._row(conn, user_id)
        if row is not None:
            return row
        now = db.now_ts()
        conn.execute(
            "INSERT INTO contributor_nodes(user_id,node_id,created_at,updated_at) VALUES(?,?,?,?)",
            (user_id, "local-" + secrets.token_urlsafe(9), now, now),
        )
        conn.commit()
        return self._row(conn, user_id)

    @staticmethod
    def _json(row):
        return {
            "node_id": row["node_id"],
            "device_uuid": row["device_uuid"],
            "enabled": bool(row["enabled"]),
            "effective": row["effective"],
            "status": row["effective"],
            "upload_limit_mbps": row["upload_limit_mbps"],
            "monthly_limit_bytes": row["monthly_limit_bytes"],
            "cpu_limit_percent": row["cpu_limit_percent"],
            "limits": {
                "upload_limit_mbps": row["upload_limit_mbps"],
                "monthly_limit_bytes": row["monthly_limit_bytes"],
                "cpu_limit_percent": row["cpu_limit_percent"],
            },
            "schedule": json.loads(row["schedule"] or "{}"),
            "revision": row["revision"],
            "today_bytes": row["today_bytes"],
            "month_bytes": row["month_bytes"],
            "today_points": row["today_points"],
            "month_points": row["month_points"],
            "active_users": row["active_users"],
            "last_heartbeat_at": row["last_heartbeat"],
            "online_until": row["online_until"],
            "error_code": row["last_error"] or None,
            "source": "local-isolated",
        }

    def get(self, req):
        conn, user = self._user(req)
        try:
            row = self._ensure(conn, user["id"])
            if row["effective"] == "online" and row["online_until"] is not None \
                    and row["online_until"] <= db.now_ts():
                conn.execute(
                    "UPDATE contributor_nodes SET effective='offline',last_error=?,updated_at=?"
                    " WHERE user_id=?",
                    ("heartbeat-expired", db.now_ts(), user["id"]),
                )
                conn.commit()
                row = self._row(conn, user["id"])
            return json_response(self._json(row))
        finally:
            conn.close()

    def update(self, req):
        body = self.api._json(req)
        enabled = body.get("enabled")
        if type(enabled) is not bool:
            raise ApiError(400, "enabled 必须是布尔值")
        for key in ("upload_limit_mbps", "monthly_limit_bytes", "cpu_limit_percent"):
            value = body.get(key, 0)
            if type(value) is not int or value < 0:
                raise ApiError(400, f"{key} 必须是非负整数")
        schedule = self._schedule(body)
        conn, user = self._user(req)
        try:
            row = self._ensure(conn, user["id"])
            revision = body.get("revision")
            if revision is not None and (type(revision) is not int or revision != row["revision"]):
                raise ApiError(409, "贡献配置版本已变化，请重新读取")
            new_revision = row["revision"] + 1
            effective = "starting" if enabled else "stopping"
            conn.execute(
                "UPDATE contributor_nodes SET enabled=?,effective=?,upload_limit_mbps=?,"
                "monthly_limit_bytes=?,cpu_limit_percent=?,schedule=?,revision=?,last_error='',updated_at=?"
                " WHERE user_id=?",
                (int(enabled), effective, body.get("upload_limit_mbps", 0),
                 body.get("monthly_limit_bytes", 0), body.get("cpu_limit_percent", 0),
                 schedule, new_revision, db.now_ts(), user["id"]),
            )
            conn.commit()
            return json_response({**self._json(self._row(conn, user["id"])),
                                  "request_id": body.get("request_id", ""),
                                  "state": "queued", "config_revision": new_revision}, 202)
        finally:
            conn.close()

    def self_test(self, req):
        conn, user = self._user(req)
        try:
            row = self._ensure(conn, user["id"])
            if not row["enabled"]:
                raise ApiError(409, "请先打开贡献开关")
            now = db.now_ts()
            conn.execute(
                "UPDATE contributor_nodes SET effective='online',last_heartbeat=?,online_until=?,"
                "updated_at=? WHERE user_id=?",
                (now, now + 120, now, user["id"]),
            )
            conn.commit()
            return json_response({**self._json(self._row(conn, user["id"])),
                                  "self_test": {"rtt_ms": 1, "bandwidth_mbps": 0},
                                  "state": "online"})
        finally:
            conn.close()

    def heartbeat(self, req):
        conn, user = self._user(req)
        try:
            row = self._ensure(conn, user["id"])
            if not row["enabled"]:
                raise ApiError(409, "贡献节点未启用")
            now = db.now_ts()
            conn.execute(
                "UPDATE contributor_nodes SET effective='online',last_heartbeat=?,online_until=?,"
                "updated_at=? WHERE user_id=?",
                (now, now + 120, now, user["id"]),
            )
            conn.commit()
            return json_response(self._json(self._row(conn, user["id"])))
        finally:
            conn.close()

    def stop(self, req):
        conn, user = self._user(req)
        try:
            row = self._ensure(conn, user["id"])
            now = db.now_ts()
            conn.execute(
                "UPDATE contributor_nodes SET enabled=0,effective='stopped',online_until=NULL,"
                "last_heartbeat=NULL,revision=?,updated_at=? WHERE user_id=?",
                (row["revision"] + 1, now, user["id"]),
            )
            conn.commit()
            return json_response({**self._json(self._row(conn, user["id"])),
                                  "accepting_new_sessions": False, "stopped_at": now})
        finally:
            conn.close()
