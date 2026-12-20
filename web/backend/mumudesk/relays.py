"""Approved hbbr endpoints and node-reported TCP payload totals."""

from contextlib import closing
import base64
import binascii
import hmac
from ipaddress import IPv4Address
import secrets
import sqlite3

from . import db, security
from .api import ApiError, json_response


def endpoint(value, private=False):
    if not isinstance(value, str):
        raise ApiError(400, "请输入 IPv4 地址和端口")
    host, _, port = value.strip().partition(":")
    try:
        ip = IPv4Address(host)
    except ValueError:
        raise ApiError(400, "请输入 IPv4 地址和端口") from None
    if (not port.isascii() or not port.isdecimal() or len(port) > 5 or not 1024 <= int(port) <= 65535
            or ip.is_loopback or ip.is_multicast or ip.is_unspecified or ip.is_link_local
            or ip.is_reserved or (not private and not ip.is_global)):
        raise ApiError(400, "中转地址或端口不可用")
    return f"{ip}:{int(port)}"


class RelayRegistry:
    def __init__(self, api):
        self.api = api
        self.official = list(dict.fromkeys(
            endpoint(s, api.cfg.dev_mode) for s in api.cfg.official_relays
        ))
        if len(self.official) > 2:
            raise ValueError("最多配置两台官方中转")

    def routes(self):
        return [
            ("GET", r"/api/relay/nodes", self.directory),
            ("GET", r"/api/console/relays", self.mine),
            ("POST", r"/api/console/relays", self.submit),
            ("DELETE", r"/api/console/relays/(\d+)", self.withdraw),
            ("POST", r"/api/relay/nodes/(\d+)/usage", self.report),
            ("GET", r"/api/admin/relays", self.review),
            ("POST", r"/api/admin/relays", self.admin_create),
            ("PATCH", r"/api/admin/relays/(\d+)", self.admin_update),
            ("POST", r"/api/admin/relays/(\d+)/disable", self.admin_disable),
            ("POST", r"/api/admin/relays/(\d+)/status", self.status),
        ]

    def directory(self, req):
        nodes = [{"endpoint": host, "shared": False} for host in self.official]
        with closing(self.api._db()) as conn:
            rows = conn.execute(
                "SELECT n.endpoint FROM relay_nodes n JOIN users u ON n.owner_id=u.id"
                " WHERE u.status=1 AND n.status='approved' AND n.hbbr_reachable=1 AND n.last_report>=?"
                " ORDER BY n.last_report DESC, n.id LIMIT 4", (db.now_ts() - 90,)
            )
            for row in rows:
                try:
                    host = endpoint(row["endpoint"], self.api.cfg.dev_mode)
                except ApiError:
                    continue
                if host not in self.official:
                    nodes.append({"endpoint": host, "shared": True})
        response = json_response({"nodes": nodes})
        response.headers["Cache-Control"] = "no-store"
        return response

    def mine(self, req):
        return self._list(req, False)

    def review(self, req):
        if req.query.get("schema") == ["2"]:
            return self._directory_snapshot(req)
        return self._list(req, True)

    @staticmethod
    def _directory_revision(conn):
        row = conn.execute("SELECT value FROM console_settings WHERE key='relay_directory_revision'").fetchone()
        try:
            return max(1, int(row["value"])) if row else 1
        except (TypeError, ValueError):
            return 1

    @classmethod
    def _bump_directory_revision(cls, conn):
        revision = cls._directory_revision(conn) + 1
        now = db.now_ts()
        conn.execute(
            "INSERT INTO console_settings(key,value,updated_at) VALUES('relay_directory_revision',?,?)"
            " ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at",
            (str(revision), now),
        )
        return revision

    @staticmethod
    def _metadata(changes):
        region = str(changes.get("region", "")).strip()
        carrier = str(changes.get("carrier", "")).strip()
        if len(region) > 64 or len(carrier) > 64:
            raise ApiError(400, "地区或运营商名称过长")
        bandwidth = changes.get("bandwidth_mbps")
        if type(bandwidth) is not int or not 1 <= bandwidth <= 100000:
            raise ApiError(400, "带宽必须是 1 至 100000 Mbps 的整数")
        weight = changes.get("weight", 50)
        if type(weight) is not int or not 1 <= weight <= 100:
            raise ApiError(400, "权重必须是 1 至 100 的整数")
        public_key = changes.get("public_key")
        if not isinstance(public_key, str) or len(public_key) > 128:
            raise ApiError(400, "节点公钥格式错误")
        try:
            if len(base64.b64decode(public_key, validate=True)) != 32:
                raise ValueError
        except (ValueError, binascii.Error):
            raise ApiError(400, "节点公钥必须是 32 字节 Base64") from None
        return region, carrier, bandwidth, weight, public_key

    def _directory_snapshot(self, req):
        with closing(self.api._db()) as conn:
            self.api._require_admin(conn, req)
            rows = conn.execute(
                "SELECT id,label,endpoint,status,transferred,last_report,hbbr_reachable,region,carrier,bandwidth_mbps,weight,public_key,config_revision,created_at FROM relay_nodes"
                " ORDER BY id ASC"
            ).fetchall()
            items = []
            revision = self._directory_revision(conn)
            for host in self.official:
                items.append({"id": "official-" + host.replace(':', '-'), "kind": "official", "name": host,
                              "endpoint": host, "region": "官方", "carrier": "官方中转",
                              "bandwidth_mbps": None, "weight": 100, "public_key": "", "enabled": True,
                              "healthy": None, "config_revision": 1})
            for row in rows:
                items.append({"id": str(row["id"]), "kind": "contributor", "name": row["label"],
                              "endpoint": row["endpoint"], "region": row["region"], "carrier": row["carrier"],
                              "bandwidth_mbps": row["bandwidth_mbps"], "weight": row["weight"],
                              "public_key": row["public_key"], "enabled": row["status"] == "approved",
                              "healthy": bool(row["hbbr_reachable"]) if row["hbbr_reachable"] is not None else None,
                              "config_revision": row["config_revision"], "status": row["status"]})
            return json_response({"schema": 2, "revision": revision, "config_revision": revision,
                                  "items": items, "next_cursor": None, "server_time": db.now_ts()})

    def _list(self, req, admin):
        with closing(self.api._db()) as conn:
            user = self.api._require_admin(conn, req) if admin else self.api._auth(conn, req)
            rows = conn.execute(
                "SELECT id,label,endpoint,status,transferred,last_report,hbbr_reachable,created_at FROM relay_nodes"
                + ("" if admin else " WHERE owner_id=?") + " ORDER BY id DESC",
                () if admin else (user["id"],),
            )
            return json_response({"nodes": [dict(row) for row in rows], "official": self.official,
                                  "server_time": db.now_ts()})

    def submit(self, req):
        body = self.api._json(req)
        with closing(self.api._db()) as conn:
            user = self.api._auth(conn, req)
            label = body.get("label")
            if (not isinstance(label, str) or not 1 <= len(label.strip()) <= 40
                    or not label.isprintable()):
                raise ApiError(400, "节点名称应为 1 至 40 个可显示字符")
            host = endpoint(body.get("endpoint"), self.api.cfg.dev_mode)
            if host in self.official:
                raise ApiError(409, "此地址已由官方中转使用")
            token = secrets.token_urlsafe(32)
            try:
                node = conn.execute(
                    "INSERT INTO relay_nodes(owner_id,label,endpoint,report_hash,created_at)"
                    " VALUES(?,?,?,?,?)",
                    (user["id"], label.strip(), host, security.token_hash(token), db.now_ts()),
                ).lastrowid
                conn.commit()
            except sqlite3.IntegrityError:
                raise ApiError(409, "此地址已登记") from None
            response = json_response({"id": node, "status": "pending", "report_token": token}, 201)
            response.headers["Cache-Control"] = "no-store"
            return response

    def report(self, req, node):
        header = req.headers.get("authorization", "")
        token = header[7:].strip() if header.lower().startswith("bearer ") else ""
        with closing(self.api._db()) as conn:
            row = conn.execute(
                "SELECT report_hash FROM relay_nodes n JOIN users u ON u.id=n.owner_id"
                " WHERE n.id=? AND n.status!='withdrawn' AND u.status=1", (node,)
            ).fetchone()
            if not row or not token or not hmac.compare_digest(security.token_hash(token), row[0]):
                raise ApiError(401, "节点凭证无效")
            body = self.api._json(req)
            total = body.get("transferred")
            reachable = body.get("hbbr_reachable")
            if reachable is not None and type(reachable) is not bool:
                raise ApiError(400, "中转端口检测结果必须是布尔值")
            if type(total) is not int or not 0 <= total < 2**63:
                raise ApiError(400, "流量计数必须是非负整数字节")
            # Reports carry a persistent absolute meter. Retries cannot double count.
            updated = conn.execute(
                "UPDATE relay_nodes SET transferred=?,last_report=?,hbbr_reachable=?"
                " WHERE id=? AND transferred<=? AND status!='withdrawn'",
                (total, db.now_ts(), reachable, node, total),
            ).rowcount
            if not updated:
                raise ApiError(409, "累计流量回退或节点已经撤回")
            conn.commit()
            return json_response({"ok": True, "transferred": total})

    def status(self, req, node):
        with closing(self.api._db()) as conn:
            self.api._require_admin(conn, req)
            status = self.api._json(req).get("status")
            if status not in ("approved", "paused"):
                raise ApiError(400, "审批状态无效")
            updated = conn.execute(
                "UPDATE relay_nodes SET status=? WHERE id=? AND status!='withdrawn'",
                (status, node),
            ).rowcount
            if not updated:
                raise ApiError(404, "节点不存在或已撤回")
            conn.commit()
            return json_response({"ok": True, "status": status})

    def admin_create(self, req):
        body = self.api._json(req)
        changes = body.get("changes", body)
        label = str(changes.get("name", changes.get("label", ""))).strip()
        host = endpoint(changes.get("endpoint"), self.api.cfg.dev_mode)
        if not label or len(label) > 80:
            raise ApiError(400, "节点名称无效")
        region, carrier, bandwidth, weight, public_key = self._metadata(changes)
        with closing(self.api._db()) as conn:
            admin = self.api._require_admin(conn, req)
            if host in self.official:
                raise ApiError(409, "官方节点已存在")
            token = secrets.token_urlsafe(32)
            try:
                cur = conn.execute(
                    "INSERT INTO relay_nodes(owner_id,label,endpoint,status,report_hash,region,carrier,bandwidth_mbps,weight,public_key,config_revision,created_at)"
                    " VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                    (admin["id"], label, host, "approved", security.token_hash(token), region, carrier,
                     bandwidth, weight, public_key, 1, db.now_ts()),
                )
            except sqlite3.IntegrityError:
                raise ApiError(409, "此中转地址已存在") from None
            revision = self._bump_directory_revision(conn)
            conn.commit()
            return json_response({"id": str(cur.lastrowid), "revision": revision, "config_revision": 1,
                                  "published_at": db.now_ts(), "enabled": True, "name": label,
                                  "endpoint": host, "region": region, "carrier": carrier,
                                  "bandwidth_mbps": bandwidth, "weight": weight, "public_key": public_key}, 201)

    def admin_update(self, req, node):
        body = self.api._json(req)
        changes = body.get("changes", {})
        with closing(self.api._db()) as conn:
            self.api._require_admin(conn, req)
            row = conn.execute("SELECT * FROM relay_nodes WHERE id=?", (node,)).fetchone()
            if row is None:
                raise ApiError(404, "节点不存在")
            supplied = body.get("config_revision")
            if supplied is not None and supplied != row["config_revision"]:
                raise ApiError(409, "目录节点已变化，请刷新")
            label = str(changes.get("name", changes.get("label", row["label"]))).strip()
            host = endpoint(changes.get("endpoint", row["endpoint"]), self.api.cfg.dev_mode)
            enabled = changes.get("enabled", row["status"] == "approved")
            if type(enabled) is not bool:
                raise ApiError(400, "启用状态无效")
            merged = {"region": changes.get("region", row["region"]),
                      "carrier": changes.get("carrier", row["carrier"]),
                      "bandwidth_mbps": changes.get("bandwidth_mbps", row["bandwidth_mbps"]),
                      "weight": changes.get("weight", row["weight"]),
                      "public_key": changes.get("public_key", row["public_key"])}
            region, carrier, bandwidth, weight, public_key = self._metadata(merged)
            config_revision = row["config_revision"] + 1
            conn.execute("UPDATE relay_nodes SET label=?,endpoint=?,status=?,region=?,carrier=?,bandwidth_mbps=?,weight=?,public_key=?,config_revision=? WHERE id=?",
                         (label, host, "approved" if enabled else "paused", region, carrier, bandwidth, weight, public_key, config_revision, node))
            revision = self._bump_directory_revision(conn)
            conn.commit()
            return json_response({"id": str(node), "revision": revision, "config_revision": config_revision,
                                  "published_at": db.now_ts(), "enabled": enabled,
                                  "name": label, "endpoint": host, "region": region, "carrier": carrier,
                                  "bandwidth_mbps": bandwidth, "weight": weight, "public_key": public_key})

    def admin_disable(self, req, node):
        with closing(self.api._db()) as conn:
            self.api._require_admin(conn, req)
            updated = conn.execute("UPDATE relay_nodes SET status='paused' WHERE id=?", (node,)).rowcount
            if not updated:
                raise ApiError(404, "节点不存在")
            revision = self._bump_directory_revision(conn)
            conn.commit()
            row = conn.execute("SELECT config_revision FROM relay_nodes WHERE id=?", (node,)).fetchone()
            return json_response({"id": str(node), "revision": revision, "config_revision": row["config_revision"],
                                  "published_at": db.now_ts(), "enabled": False})

    def withdraw(self, req, node):
        with closing(self.api._db()) as conn:
            user = self.api._auth(conn, req)
            updated = conn.execute(
                "UPDATE relay_nodes SET status='withdrawn',report_hash=''"
                " WHERE id=? AND owner_id=? AND status!='withdrawn'", (node, user["id"])
            ).rowcount
            if not updated:
                raise ApiError(404, "找不到可撤回的节点")
            conn.commit()
            return json_response({"ok": True})
