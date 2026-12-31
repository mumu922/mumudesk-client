"""Split a MuMuDesk Windows package into signed, independently verifiable chunks."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


def split(data):
    # The portable packer compresses each file separately. Start a new block
    # at each file so a changed DLL does not shift every subsequent asset.
    start = data.find(b"rustdesk\x00\x00\x00")
    while start != -1 and data[start + 12:start + 14] not in (b".\\", b"./"):
        start = data.find(b"rustdesk\x00\x00\x00", start + 1)
    if data[:2] != b"MZ" or start < 0 or not 0 < len(data) <= 256 * 1024**2:
        raise ValueError("expected a Windows portable package")
    pos = start + 8
    cuts = [0, pos]
    while data[pos:pos + 8] != b"rustdesk":
        for _ in range(2):
            count = int.from_bytes(data[pos:pos + 4], "big")
            pos += 4 + count
        pos += 32
        if pos >= len(data):
            raise ValueError("truncated package")
        cuts.append(pos)
    cuts.append(len(data))
    for left, right in zip(cuts, cuts[1:]):
        for offset in range(left, right, 1024 * 1024):
            part = data[offset:min(offset + 1024 * 1024, right)]
            yield offset, hashlib.sha256(part).hexdigest(), part


def prepare(package, previous, build, output, key, openssl):
    if build < 1 or key.resolve().is_relative_to(output.resolve()):
        raise ValueError("use a positive build and keep the signing key outside the served directory")
    data = package.read_bytes()
    base = previous.read_bytes() if previous else None
    available = {digest: offset for offset, digest, _ in split(base)} if base else {}
    out = output / "chunks"
    out.mkdir(parents=True, exist_ok=True)
    chunks = []
    for _, digest, part in split(data):
        chunks.append({"size": len(part), "hash": digest, "offset": available.get(digest)})
        target = out / digest
        if not target.exists() or hashlib.sha256(target.read_bytes()).hexdigest() != digest:
            with tempfile.NamedTemporaryFile(dir=out, delete=False) as tmp:
                tmp.write(part)
            Path(tmp.name).replace(target)
    info = {"format": "mumudesk-win-x64-v1", "build": build, "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(), "chunks": chunks,
            "base": hashlib.sha256(base).hexdigest() if base else None}
    raw = json.dumps(info, separators=(",", ":")).encode()
    with tempfile.TemporaryDirectory() as tmp:
        payload = Path(tmp) / "manifest"
        payload.write_bytes(raw)
        signature = subprocess.check_output(
            [openssl, "pkeyutl", "-sign", "-rawin", "-inkey", str(key), "-in", str(payload)])
    if len(signature) != 64:
        raise ValueError("expected an Ed25519 signing key")
    manifest = json.dumps({"payload": base64.b64encode(raw).decode(),
                           "signature": base64.b64encode(signature).decode()}).encode()
    if len(manifest) > 1024**2:
        raise ValueError("oversized manifest")
    with tempfile.NamedTemporaryFile(dir=output, delete=False) as tmp:
        tmp.write(manifest)
    Path(tmp.name).replace(output / "manifest.json")
    print("build", build, "full", len(data), "delta", sum(c["size"] for c in chunks if c["offset"] is None),
          "manifest", len(manifest), "sha256", info["sha256"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    parser.add_argument("--previous", type=Path)
    parser.add_argument("--build", type=int, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--key", type=Path, required=True)
    parser.add_argument("--openssl", default="openssl")
    prepare(**vars(parser.parse_args()))
