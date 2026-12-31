"""Authenticated, direction-aware Web relay usage receipts.

The browser reports independent bytes sent and received.  A previous
implementation used ``min(tx, rx)`` which discarded almost all one-way video
traffic.  Receipts keep both directions and settle only monotonic samples.
"""

from __future__ import annotations

from contextlib import closing

from . import db
from .api import ApiError, json_response


class RelaySessionUsage:
    def __init__(self, api):
        self.api = api

    def routes(self):
        return [("POST", r"/api/relay/sessions/([^/]+)/usage", self.record)]

    def record(self, req, session_id):
        body = self.api._json(req)
        role = body.get("role")
        seq = body.get("seq")
        tx = body.get("tx_bytes")
        rx = body.get("rx_bytes")
        route = str(body.get("route", "")).strip()
        node_id = str(body.get("node_id", "")).strip()
        observed = body.get("observed_at", db.now_ts())
        if role not in ("consumer", "contributor"):
            raise ApiError(400, "流量角色无效")
        if type(seq) is not int or seq < 1:
            raise ApiError(400, "流量序号无效")
        if type(tx) is not int or tx < 0 or type(rx) is not int or rx < 0:
            raise ApiError(400, "上行和下行流量必须是非负整数")
        if type(observed) is not int:
            raise ApiError(400, "观测时间无效")
        with closing(self.api._db()) as conn:
            user = self.api._auth(conn, req)
            previous = conn.execute(
                "SELECT seq,tx_bytes,rx_bytes,anomaly FROM relay_session_usage "
                "WHERE user_id=? AND session_id=? AND role=? ORDER BY seq DESC LIMIT 1",
                (user["id"], session_id, role),
            ).fetchone()
            if previous and seq <= previous["seq"]:
                # Retries are idempotent and return the last known direction
                # totals.  They never create a second settlement.
                return json_response(self._receipt(session_id, role, previous["seq"],
                                                   previous["tx_bytes"], previous["rx_bytes"],
                                                   route, node_id, previous["anomaly"]))
            anomaly = ""
            if previous and (tx < previous["tx_bytes"] or rx < previous["rx_bytes"]):
                anomaly = "counter_decreased"
            conn.execute(
                "INSERT INTO relay_session_usage(user_id,session_id,role,seq,tx_bytes,rx_bytes,route,node_id,anomaly,observed_at,created_at)"
                "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                (user["id"], session_id, role, seq, tx, rx, route, node_id, anomaly, observed, db.now_ts()),
            )
            conn.commit()
            return json_response(self._receipt(session_id, role, seq, tx, rx, route, node_id, anomaly))

    @staticmethod
    def _receipt(session_id, role, seq, tx, rx, route, node_id, anomaly):
        total = tx + rx
        return {
            # A single endpoint cannot prove the opposite direction. Keep the
            # receipt visible for diagnostics, but never turn it into a points
            # settlement until both sides have supplied monotonic counters.
            "ok": not bool(anomaly),
            "session_id": session_id,
            "role": role,
            "seq": seq,
            "upstream_bytes": tx,
            "downstream_bytes": rx,
            "billable_bytes": total,
            "route": route,
            "node_id": node_id,
            "status": "anomaly" if anomaly else "recorded_unsettled",
            "anomaly": anomaly or None,
            "settlement": "pending",
            "settlement_reason": "需要双方方向计数后才能结算" if not anomaly else "计数回退，等待人工核对",
        }
