"""Authenticated Web remote-session tickets and the paired WSS gateway.

The account console and the WebSocket gateway intentionally have separate
transports.  The console issues short-lived, single-session tickets while a
deployment-owned reverse proxy routes ``/signal`` and ``/relay`` upgrades to
the loopback gateway.  This module never invents a device identity and never
connects to an arbitrary address supplied by a browser.

The optional ``websockets`` package is imported only when the gateway is
started.  A deployment without it stays fail-closed at the ticket endpoint.
"""

from __future__ import annotations

import base64
import binascii
import ipaddress
import json
import logging
import re
import secrets
import socket
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, Iterable, Optional, Tuple


log = logging.getLogger("mumudesk.web_gateway")

_SESSION_RE = re.compile(r"^/api/web/sessions/([A-Za-z0-9_-]{1,128})/(signal|relay)$")
_MAX_DIRECTORY_BYTES = 2 * 1024 * 1024
_MAX_SIGNAL_BYTES = 64 * 1024
_MAX_RELAY_BYTES = 16 * 1024 * 1024
_MAX_TICKET_BYTES = 4096
_ALLOWED_SIGNAL_TYPES = {
    "open", "offer", "answer", "candidate", "ice_candidate", "relay_required",
    "relay", "ready", "close", "closed", "disconnect", "ping", "pong",
}


class WebGatewayError(Exception):
    """A safe, user-facing gateway configuration or authorization error."""


class WebGatewayUnavailable(WebGatewayError):
    """The deployment has not supplied the trusted gateway prerequisites."""


def _now() -> int:
    return int(time.time())


def _bound_port(server_socket: Any, fallback: int) -> int:
    if isinstance(server_socket, (list, tuple)):
        server_socket = next(iter(server_socket), None)
    if server_socket is None:
        return fallback
    try:
        return int(server_socket.getsockname()[1])
    except (AttributeError, IndexError, OSError, TypeError, ValueError):
        return fallback


def _token() -> str:
    return secrets.token_urlsafe(32)


def _decode_b64(value: Any, *, name: str, max_bytes: int) -> bytes:
    if not isinstance(value, str) or not value or len(value) > max_bytes * 2:
        raise WebGatewayError(f"{name} 格式无效")
    try:
        raw = base64.b64decode(value.encode("ascii"), validate=True)
    except (UnicodeEncodeError, binascii.Error, ValueError) as exc:
        raise WebGatewayError(f"{name} 格式无效") from exc
    if len(raw) > max_bytes:
        raise WebGatewayError(f"{name} 过大")
    return raw


def _read_varint(data: bytes, offset: int) -> tuple[int, int]:
    value = 0
    shift = 0
    while offset < len(data) and shift <= 63:
        byte = data[offset]
        offset += 1
        value |= (byte & 0x7F) << shift
        if not byte & 0x80:
            return value, offset
        shift += 7
    raise WebGatewayError("设备签名中的 protobuf 无效")


def _skip_field(data: bytes, offset: int, wire: int) -> int:
    if wire == 0:
        return _read_varint(data, offset)[1]
    if wire == 1:
        end = offset + 8
    elif wire == 2:
        length, offset = _read_varint(data, offset)
        end = offset + length
    elif wire == 5:
        end = offset + 4
    else:
        raise WebGatewayError("设备签名中的 protobuf 字段无效")
    if end > len(data):
        raise WebGatewayError("设备签名中的 protobuf 被截断")
    return end


def _decode_id_pk(data: bytes) -> tuple[str, bytes]:
    """Decode the small rendezvous ``IdPk`` protobuf without a dependency."""
    device_id = None
    public_key = None
    offset = 0
    while offset < len(data):
        tag, offset = _read_varint(data, offset)
        field, wire = tag >> 3, tag & 7
        if wire == 2:
            length, start = _read_varint(data, offset)
            end = start + length
            if end > len(data):
                raise WebGatewayError("设备签名中的 IdPk 被截断")
            value = data[start:end]
            offset = end
            if field == 1:
                try:
                    device_id = value.decode("utf-8")
                except UnicodeDecodeError as exc:
                    raise WebGatewayError("设备签名中的 ID 无效") from exc
            elif field == 2:
                public_key = value
        else:
            offset = _skip_field(data, offset, wire)
    if not isinstance(device_id, str) or not device_id or not isinstance(public_key, bytes):
        raise WebGatewayError("设备签名缺少 IdPk")
    if len(public_key) != 32:
        raise WebGatewayError("设备签名公钥长度无效")
    return device_id, public_key


def _verify_signed_id(signed_id_pk: str, expected_id: str, root_key: str) -> None:
    """Verify the ID-server Ed25519 envelope used by the native peer handshake."""
    if not root_key:
        raise WebGatewayUnavailable("未配置 ID 服务器签名公钥")
    envelope = _decode_b64(signed_id_pk, name="signed_id_pk", max_bytes=3072)
    root = _decode_b64(root_key, name="ID 服务器签名公钥", max_bytes=32)
    if len(envelope) <= 64 or len(root) != 32:
        raise WebGatewayError("设备签名长度无效")
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    except ImportError as exc:
        raise WebGatewayUnavailable("未安装 cryptography，无法验证设备签名") from exc
    try:
        Ed25519PublicKey.from_public_bytes(root).verify(envelope[:64], envelope[64:])
    except Exception as exc:  # cryptography uses InvalidSignature without a stable import requirement
        raise WebGatewayError("设备签名校验失败") from exc
    signed_id, public_key = _decode_id_pk(envelope[64:])
    if signed_id != expected_id or len(public_key) != 32:
        raise WebGatewayError("设备签名与目标 ID 不匹配")


def _safe_peer_addr(value: Any) -> str:
    if not isinstance(value, str) or len(value) > 128:
        raise WebGatewayError("被控端地址无效")
    value = value.strip()
    try:
        if value.startswith("["):
            host, port_text = value.rsplit("]:", 1)
            host = host[1:]
        else:
            host, port_text = value.rsplit(":", 1)
        address = ipaddress.ip_address(host)
        port = int(port_text)
    except (ValueError, TypeError):
        raise WebGatewayError("被控端地址无效") from None
    if not 1 <= port <= 65535 or address.is_unspecified or address.is_loopback \
            or address.is_multicast or address.is_reserved:
        raise WebGatewayError("被控端地址未被部署层确认")
    return f"[{address}]:{port}" if address.version == 6 else f"{address}:{port}"


def _directory_entries(payload: Any) -> tuple[int, Dict[str, Dict[str, Any]]]:
    if not isinstance(payload, dict):
        raise WebGatewayError("设备目录格式无效")
    revision = payload.get("revision", 0)
    if type(revision) not in (int, str):
        raise WebGatewayError("设备目录版本无效")
    try:
        revision = max(0, int(revision))
    except (TypeError, ValueError):
        raise WebGatewayError("设备目录版本无效") from None
    raw = payload.get("devices")
    if isinstance(raw, dict):
        rows: Iterable[dict[str, Any]] = [dict(value, id=key) if isinstance(value, dict) else {}
                                           for key, value in raw.items()]
    elif isinstance(raw, list):
        rows = raw
    else:
        raise WebGatewayError("设备目录缺少 devices")
    entries: Dict[str, Dict[str, Any]] = {}
    for row in rows:
        if not isinstance(row, dict):
            raise WebGatewayError("设备目录设备项无效")
        device_id = str(row.get("id") or "").strip()
        uuid = str(row.get("uuid") or "").strip()
        if not device_id or len(device_id) > 128 or not uuid or len(uuid) > 256:
            raise WebGatewayError("设备目录 ID 或 UUID 无效")
        if device_id in entries:
            raise WebGatewayError("设备目录包含重复 ID")
        if row.get("active", True) is False:
            continue
        signed_id_pk = row.get("signed_id_pk")
        if not isinstance(signed_id_pk, str) or not signed_id_pk:
            raise WebGatewayError("设备目录缺少 signed_id_pk")
        entries[device_id] = {
            "id": device_id,
            "uuid": uuid,
            "signed_id_pk": signed_id_pk,
            "peer_addr": _safe_peer_addr(row.get("peer_addr")),
            "relay": row.get("relay", True) is not False,
        }
    return revision, entries


class DeviceDirectory:
    def __init__(self, cfg):
        self.cfg = cfg

    def load(self) -> tuple[int, Dict[str, Dict[str, Any]]]:
        path = str(getattr(self.cfg, "web_device_directory", "") or "").strip()
        if not path:
            raise WebGatewayUnavailable("未配置可信 Web 设备目录")
        file = Path(path)
        try:
            if not file.is_file() or file.stat().st_size > _MAX_DIRECTORY_BYTES:
                raise WebGatewayUnavailable("可信 Web 设备目录不存在或过大")
            payload = json.loads(file.read_text(encoding="utf-8"))
        except WebGatewayError:
            raise
        except (OSError, UnicodeError, json.JSONDecodeError) as exc:
            raise WebGatewayUnavailable("可信 Web 设备目录无法读取") from exc
        revision, entries = _directory_entries(payload)
        root_key = str(getattr(self.cfg, "id_server_public_key", "") or "")
        for device_id, entry in entries.items():
            _verify_signed_id(entry["signed_id_pk"], device_id, root_key)
        return revision, entries


@dataclass
class _WebSession:
    session_id: str
    user_id: int
    owner_user_id: int
    device_id: str
    device_uuid: str
    peer_addr: str
    signed_id_pk: str
    signal_ticket: str
    relay_ticket: Optional[str]
    direct_only: bool
    directory_revision: int
    created_at: int
    expires_at: int
    authorization_used: bool = False
    invitation_delivered: bool = False
    signal_sockets: list[Any] = field(default_factory=list)
    relay_sockets: list[Any] = field(default_factory=list)
    closed: bool = False


class WebGatewayRegistry:
    """Owns all one-shot authorization and paired WebSocket state."""

    def __init__(self, cfg):
        self.cfg = cfg
        self.directory = DeviceDirectory(cfg)
        self._lock = threading.RLock()
        self._authorizations: Dict[tuple[int, str], tuple[float, bool]] = {}
        self._sessions: Dict[str, _WebSession] = {}
        self._server = None
        self._server_thread: Optional[threading.Thread] = None
        self.bound_host = ""
        self.bound_port = 0

    @property
    def ready(self) -> bool:
        return self._server is not None

    def _ensure_ready(self) -> None:
        """Reject ticket issuance unless the local WSS listener is live.

        ``app.py`` starts the optional listener after constructing the API.  A
        missing ``websockets`` package or a bind failure must therefore not
        leave the REST endpoints issuing tickets that can never be consumed.
        Keeping this check here also covers a listener that was stopped after
        an earlier authorization.
        """
        if not bool(getattr(self.cfg, "web_gateway_enabled", False)):
            raise WebGatewayUnavailable("Web 远控网关未配置或未启用")
        if self._server is None:
            raise WebGatewayUnavailable(
                "Web 远控网关未配置或未启动，请安装 websockets 并检查监听端口"
            )

    def _ticket_ttl(self) -> int:
        return max(15, min(300, int(getattr(self.cfg, "web_ticket_ttl", 120))))

    def _session_ttl(self) -> int:
        return max(60, min(24 * 3600, int(getattr(self.cfg, "web_session_ttl", 3600))))

    def authorize(self, user_id: int, device_id: str, requested_route: str, row: Dict[str, Any]) -> Dict[str, Any]:
        self._ensure_ready()
        relay = bool(row.get("relay", False)) and bool(getattr(self.cfg, "official_relays", ()))
        requested_route = requested_route if requested_route in {"auto", "direct", "relay"} else "auto"
        if requested_route == "relay" and not relay:
            raise WebGatewayUnavailable("当前设备没有可用的受信中转授权")
        with self._lock:
            self._authorizations[(user_id, device_id)] = (time.monotonic() + self._ticket_ttl(), relay)
        return {
            "allowed": True,
            "direct_only": not relay,
            "route": "official" if relay else "direct",
            "expires_in": self._ticket_ttl(),
            "message": "已允许直连，直连失败时使用官方中转" if relay else "仅允许打洞直连",
        }

    def _consume_authorization(self, user_id: int, device_id: str) -> Optional[bool]:
        with self._lock:
            item = self._authorizations.pop((user_id, device_id), None)
        if item is None or item[0] < time.monotonic():
            return None
        return bool(item[1])

    def create_session(self, user_id: int, device_id: str, device_uuid: str, row: Dict[str, Any]) -> Dict[str, Any]:
        self._ensure_ready()
        relay_authorized = self._consume_authorization(user_id, device_id)
        if relay_authorized is None:
            raise WebGatewayError("请先完成 Web 会话授权")
        now = _now()
        with self._lock:
            for old in list(self._sessions.values()):
                if old.user_id == user_id and old.device_id == device_id and not old.closed:
                    self._close_session_locked(old, "replaced")
            session_id = secrets.token_urlsafe(18).replace("-", "_")
            signal_ticket = _token()
            relay_ticket = _token() if relay_authorized and row.get("relay", False) else None
            session = _WebSession(
                session_id=session_id,
                user_id=user_id,
                owner_user_id=int(row.get("owner_user_id", user_id)),
                device_id=device_id,
                device_uuid=device_uuid,
                peer_addr=row["peer_addr"],
                signed_id_pk=row["signed_id_pk"],
                signal_ticket=signal_ticket,
                relay_ticket=relay_ticket,
                direct_only=relay_ticket is None,
                directory_revision=int(row.get("directory_revision", 0)),
                created_at=now,
                expires_at=now + self._session_ttl(),
            )
            self._sessions[session_id] = session
        return {
            "session_id": session_id,
            "signal_ticket": signal_ticket,
            "signed_id_pk": row["signed_id_pk"],
            "directory_revision": session.directory_revision,
            "allowed_transports": ["webrtc"] + ([] if session.direct_only else ["websocket-relay"]),
            "role": "consumer",
        }

    def relay_ticket(self, user_id: int, session_id: str) -> Dict[str, Any]:
        with self._lock:
            session = self._get_session_locked(session_id)
            if session.user_id != user_id:
                raise WebGatewayError("无权访问该 Web 会话")
            if session.direct_only or not session.relay_ticket:
                raise WebGatewayUnavailable("当前会话仅允许打洞直连")
            return {"relay_ticket": session.relay_ticket, "node_id": "official"}

    def take_invitation(self, user_id: int, device_id: str, device_uuid: str) -> Optional[Dict[str, Any]]:
        with self._lock:
            candidates = [s for s in self._sessions.values()
                          if not s.closed and not s.invitation_delivered and s.owner_user_id == user_id
                          and s.device_id == device_id and s.device_uuid == device_uuid
                          and s.expires_at >= _now()]
            if not candidates:
                return None
            session = min(candidates, key=lambda value: value.created_at)
            session.invitation_delivered = True
            invitation = {
                "session_id": session.session_id,
                "peer_id": session.device_id,
                "peer_addr": session.peer_addr,
                "signal_ticket": session.signal_ticket,
                "direct_only": session.direct_only,
            }
            if session.relay_ticket:
                invitation["relay_ticket"] = session.relay_ticket
            return invitation

    def delete(self, user_id: int, session_id: str) -> None:
        with self._lock:
            session = self._get_session_locked(session_id)
            if session.user_id != user_id:
                raise WebGatewayError("无权访问该 Web 会话")
            self._close_session_locked(session, "deleted")

    def _get_session_locked(self, session_id: str) -> _WebSession:
        session = self._sessions.get(session_id)
        if session is None or session.closed or session.expires_at < _now():
            if session is not None:
                self._close_session_locked(session, "expired")
            raise WebGatewayError("Web 会话不存在或已过期")
        return session

    def _close_connection(self, connection: Any) -> None:
        try:
            connection.close(code=1000, reason="session closed")
        except Exception:
            try:
                connection.close()
            except Exception:
                pass

    def _close_session_locked(self, session: _WebSession, reason: str) -> None:
        if session.closed:
            return
        session.closed = True
        for connection in session.signal_sockets + session.relay_sockets:
            self._close_connection(connection)
        session.signal_sockets.clear()
        session.relay_sockets.clear()
        self._sessions.pop(session.session_id, None)

    @staticmethod
    def _send_json(connection: Any, payload: Dict[str, Any]) -> None:
        connection.send(json.dumps(payload, ensure_ascii=False, separators=(",", ":")))

    def _check_open(self, session: _WebSession, channel: str, message: Any) -> None:
        if not isinstance(message, dict) or message.get("type") != "open":
            raise WebGatewayError("WebSocket 首帧必须是 open")
        payload = message.get("payload")
        if not isinstance(payload, dict):
            raise WebGatewayError("WebSocket open payload 无效")
        expected = session.signal_ticket if channel == "signal" else session.relay_ticket
        ticket = payload.get("signal_ticket" if channel == "signal" else "relay_ticket")
        if not expected or not isinstance(ticket, str) or not secrets.compare_digest(ticket, expected):
            raise WebGatewayError("WebSocket 会话票据无效或已重放")

    def _register_socket(self, session: _WebSession, channel: str, connection: Any) -> list[Any]:
        sockets = session.signal_sockets if channel == "signal" else session.relay_sockets
        with self._lock:
            if len(sockets) >= 2:
                raise WebGatewayError("Web 会话通道已占用")
            sockets.append(connection)
            return list(sockets)

    def _unregister_socket(self, session: _WebSession, channel: str, connection: Any) -> None:
        with self._lock:
            sockets = session.signal_sockets if channel == "signal" else session.relay_sockets
            if connection in sockets:
                sockets.remove(connection)
            if not session.closed:
                # Any half-closed signal or relay channel invalidates the
                # whole authenticated session. This prevents stale pairing.
                self._close_session_locked(session, "socket closed")

    def _pair_ready(self, session: _WebSession, channel: str, sockets: list[Any]) -> None:
        payload = {
            "type": "ready",
            "session_id": session.session_id,
            "transport": channel,
            "payload": {
                "session_id": session.session_id,
                "transport": channel,
                "signed_id_pk": session.signed_id_pk if channel == "signal" else None,
                "directory_revision": session.directory_revision,
            },
        }
        for connection in sockets:
            try:
                self._send_json(connection, payload)
            except Exception:
                self._close_session_locked(session, "ready failed")
                raise WebGatewayError("Web 会话配对失败")

    def _forward_signal(self, session: _WebSession, connection: Any, message: Any) -> None:
        if not isinstance(message, str):
            raise WebGatewayError("信令通道只接受 JSON 文本")
        if len(message.encode("utf-8")) > _MAX_SIGNAL_BYTES:
            raise WebGatewayError("信令帧过大")
        try:
            payload = json.loads(message)
        except (ValueError, TypeError) as exc:
            raise WebGatewayError("信令 JSON 无效") from exc
        if not isinstance(payload, dict) or payload.get("type") not in _ALLOWED_SIGNAL_TYPES:
            raise WebGatewayError("不允许的信令类型")
        if payload.get("type") in {"open", "ready"}:
            raise WebGatewayError("信令 open 只能出现一次")
        if payload.get("session_id") not in (None, session.session_id):
            raise WebGatewayError("信令会话不匹配")
        with self._lock:
            peer = next((item for item in session.signal_sockets if item is not connection), None)
        if peer is None:
            raise WebGatewayError("信令对端尚未配对")
        peer.send(message)

    def _forward_relay(self, session: _WebSession, connection: Any, message: Any) -> None:
        if isinstance(message, str):
            try:
                payload = json.loads(message)
            except (ValueError, TypeError) as exc:
                raise WebGatewayError("中继控制帧 JSON 无效") from exc
            if not isinstance(payload, dict) or payload.get("type") in {"close", "closed", "disconnect"}:
                raise WebGatewayError("中继已关闭")
            raise WebGatewayError("中继仅转发已认证二进制帧")
        if not isinstance(message, (bytes, bytearray, memoryview)):
            raise WebGatewayError("中继帧必须是二进制")
        raw = bytes(message)
        if not raw or len(raw) > _MAX_RELAY_BYTES:
            raise WebGatewayError("中继帧大小无效")
        with self._lock:
            peer = next((item for item in session.relay_sockets if item is not connection), None)
        if peer is None:
            raise WebGatewayError("中继对端尚未配对")
        peer.send(raw)

    def _handle_socket(self, connection: Any, session_id: str, channel: str) -> None:
        session = None
        try:
            with self._lock:
                session = self._get_session_locked(session_id)
            first = connection.recv(timeout=self._ticket_ttl())
            if isinstance(first, bytes):
                raise WebGatewayError("WebSocket 首帧必须是 JSON open")
            try:
                opening = json.loads(first)
            except (ValueError, TypeError) as exc:
                raise WebGatewayError("WebSocket open JSON 无效") from exc
            self._check_open(session, channel, opening)
            sockets = self._register_socket(session, channel, connection)
            if len(sockets) == 2:
                self._pair_ready(session, channel, sockets)
            else:
                # A gateway has no reason to expose a half-paired channel as
                # connected. The next peer must arrive before any data moves.
                with self._lock:
                    if channel == "signal":
                        session.signal_sockets[:] = sockets
                    else:
                        session.relay_sockets[:] = sockets
            while True:
                message = connection.recv(timeout=max(30, self._session_ttl()))
                with self._lock:
                    if session.closed:
                        raise WebGatewayError("Web 会话已关闭")
                if channel == "signal":
                    self._forward_signal(session, connection, message)
                else:
                    self._forward_relay(session, connection, message)
        except Exception as exc:
            if not isinstance(exc, WebGatewayError):
                log.debug("Web gateway socket ended: %s", exc)
            else:
                try:
                    self._send_json(connection, {"type": "error", "message": str(exc)})
                except Exception:
                    pass
        finally:
            if session is not None:
                self._unregister_socket(session, channel, connection)
            self._close_connection(connection)

    def websocket_handler(self, connection: Any) -> None:
        path = getattr(connection, "path", "")
        if not path:
            request = getattr(connection, "request", None)
            path = getattr(request, "path", "") if request is not None else ""
        path = str(path or "")
        match = _SESSION_RE.fullmatch(path.split("?", 1)[0])
        if not match:
            self._close_connection(connection)
            return
        self._handle_socket(connection, match.group(1), match.group(2))

    def start(self) -> bool:
        if self._server is not None:
            return True
        if not bool(getattr(self.cfg, "web_gateway_enabled", False)):
            return False
        try:
            from websockets.sync.server import serve
        except ImportError:
            log.error("Web gateway disabled: install websockets before enabling it")
            return False
        host = str(getattr(self.cfg, "web_gateway_host", "127.0.0.1") or "127.0.0.1")
        port = int(getattr(self.cfg, "web_gateway_port", 0))
        if not 0 <= port <= 65535:
            log.error("Web gateway disabled: invalid port")
            return False
        try:
            self._server = serve(
                self.websocket_handler,
                host=host,
                port=port,
                max_size=(None, _MAX_RELAY_BYTES),
                ping_interval=20,
                ping_timeout=20,
                server_header="MuMuDeskWebGateway/1",
            )
            self._server.__enter__()
            self.bound_host = host
            self.bound_port = _bound_port(self._server.socket, port)
        except Exception:
            log.exception("Web gateway failed to bind")
            self._server = None
            return False
        self._server_thread = threading.Thread(target=self._server.serve_forever,
                                               name="mumudesk-web-gateway", daemon=True)
        self._server_thread.start()
        return True

    def stop(self) -> None:
        server, self._server = self._server, None
        if server is not None:
            try:
                server.shutdown()
            except Exception:
                log.debug("Web gateway shutdown failed", exc_info=True)
            try:
                server.__exit__(None, None, None)
            except Exception:
                pass
        with self._lock:
            for session in list(self._sessions.values()):
                self._close_session_locked(session, "gateway stopped")
            self._authorizations.clear()
        thread, self._server_thread = self._server_thread, None
        if thread and thread.is_alive():
            thread.join(timeout=2)


__all__ = ["DeviceDirectory", "WebGatewayError", "WebGatewayRegistry", "WebGatewayUnavailable"]
