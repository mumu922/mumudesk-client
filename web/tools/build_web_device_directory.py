#!/usr/bin/env python3
"""Validate a trusted hbbs/deployment export and write the Web device directory.

The source file must be produced by the deployment that owns hbbs/relay data.
This command never discovers devices from a browser request and never creates a
signature.  It verifies every ``signed_id_pk`` against the configured ID-server
root before replacing the output file atomically.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
from pathlib import Path
from typing import Any

BACKEND_DIR = Path(__file__).resolve().parents[1] / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from mumudesk.web_gateway import (  # noqa: E402
    WebGatewayError,
    _directory_entries,
    _verify_signed_id,
)


def _read_json(path: str) -> Any:
    if path == "-":
        raw = sys.stdin.buffer.read()
    else:
        raw = Path(path).read_bytes()
    return json.loads(raw.decode("utf-8"))


def _read_public_key(args: argparse.Namespace) -> str:
    if args.id_server_public_key_file:
        return Path(args.id_server_public_key_file).read_text(encoding="utf-8").strip()
    return str(
        args.id_server_public_key
        or os.environ.get("MUMUDESK_ID_SERVER_PUBLIC_KEY", "")
    ).strip()


def build_directory(source: Any, id_server_public_key: str) -> dict[str, Any]:
    """Return a normalized, verified directory without writing any file."""
    if not id_server_public_key:
        raise WebGatewayError(
            "必须提供 ID 服务器公钥（--id-server-public-key-file 或环境变量 MUMUDESK_ID_SERVER_PUBLIC_KEY）"
        )
    revision, entries = _directory_entries(source)
    for device_id, entry in entries.items():
        _verify_signed_id(entry["signed_id_pk"], device_id, id_server_public_key)
    return {
        "revision": revision,
        "devices": [entries[device_id] for device_id in sorted(entries)],
    }


def write_atomic(path: Path, payload: dict[str, Any]) -> None:
    path = path.resolve()
    path.parent.mkdir(parents=True, exist_ok=True)
    encoded = (json.dumps(payload, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", help="trusted hbbs/deployment JSON export, or - for stdin")
    parser.add_argument("output", type=Path, help="directory JSON path to replace atomically")
    parser.add_argument("--id-server-public-key", help="Base64 Ed25519 public key")
    parser.add_argument("--id-server-public-key-file", help="file containing the Base64 Ed25519 public key")
    args = parser.parse_args(argv)
    try:
        payload = build_directory(_read_json(args.input), _read_public_key(args))
        write_atomic(args.output, payload)
    except (OSError, UnicodeError, ValueError, WebGatewayError) as exc:
        parser.error(str(exc))
    print(f"validated {len(payload['devices'])} device entries, revision {payload['revision']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
