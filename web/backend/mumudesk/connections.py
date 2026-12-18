"""Explicit imports of completed Windows sessions. No device addresses or account secrets."""

from contextlib import closing
import json
import re

from . import db
from .api import ApiError, json_response


class ConnectionHistory:
    def __init__(self, api):
        self.api = api

    def routes(self):
        return [(method, r"/api/console/connections", self.handle)
                for method in ("GET", "POST", "DELETE")]

    @staticmethod
    def validate(item, now):
        if (not isinstance(item, dict)
                or set(item) != {"key", "tail", "kind", "incoming", "direct", "started", "seconds"}
                or not isinstance(item["key"], str) or not re.fullmatch(r"[0-9a-f]{32}", item["key"])
                or not isinstance(item["tail"], str) or not re.fullmatch(r"(?:[A-Za-z0-9_-]{4})?", item["tail"])
                or item["kind"] not in ("desktop", "file", "terminal", "rdp", "forward", "camera")
                or type(item["incoming"]) is not bool
                or (item["direct"] is not None and type(item["direct"]) is not bool)
                or type(item["started"]) is not int or item["started"] <= 0
                or type(item["seconds"]) is not int or item["seconds"] < 0
                or item["started"] + item["seconds"] * 1000 > (now + 300) * 1000):
            raise ApiError(400, "请检查记录内容、结束时间和设备时钟")

    def handle(self, req):
        with closing(self.api._db()) as conn:
            owner = self.api._auth(conn, req)["id"]
            if req.method == "POST":
                entries = self.api._json(req).get("records")
                if not isinstance(entries, list) or not 1 <= len(entries) <= 200:
                    raise ApiError(400, "每次可上传 1 至 200 条已结束的连接记录")
                now = db.now_ts()
                for item in entries:
                    self.validate(item, now)
                conn.executemany(
                    "INSERT INTO connection_history(user_id,record_id,started,payload) VALUES (?,?,?,?)"
                    " ON CONFLICT(user_id,record_id) DO NOTHING",
                    [(owner, item["key"], item["started"], json.dumps(item)) for item in entries])
                conn.execute(
                    "DELETE FROM connection_history WHERE user_id=? AND record_id IN"
                    " (SELECT record_id FROM connection_history WHERE user_id=?"
                    " ORDER BY started DESC,record_id DESC LIMIT -1 OFFSET 200)", (owner, owner))
            elif req.method == "DELETE":
                conn.execute("DELETE FROM connection_history WHERE user_id=?", (owner,))
            conn.commit()
            rows = conn.execute(
                "SELECT payload FROM connection_history WHERE user_id=? ORDER BY started DESC,record_id DESC",
                (owner,))
            response = json_response({"records": [json.loads(row[0]) for row in rows]})
            response.headers["Cache-Control"] = "no-store"
            return response
