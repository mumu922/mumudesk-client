"""Export the MuMuDesk console and /remote/ into a new static document root."""

import argparse
import hashlib
from pathlib import Path


WEB = Path(__file__).resolve().parents[1]

# Explicit public files only. Never ship a local config, test fixture or source map.
PUBLIC = {
    "frontend": (
        "index.html", "assets/icon.svg", "assets/mumu-cat.svg", "css/app.css",
        "css/mumu.css", "js/app.js", "js/api.js", "js/admin-directory.js",
    ),
    "remote": ("index.html", "remote.css"),
    "remote/src": (
        "clipboard.js", "feedback.js", "file-panel.css", "file-panel.js", "files.js", "first-frame-recovery.js", "gateway.js",
        "input.js", "page.js", "peer.js", "protobuf-schema.js", "protobuf.js",
        "rtc.js", "session.js", "video.js", "zstd.js",
    ),
    "remote/src/vendor/fzstd-0.1.1": ("index.js", "LICENSE"),
    "remote/src/vendor/jmuxer-2.1.4": ("jmuxer.min.js", "LICENSE"),
    "remote/src/vendor/peer-crypto": ("index.js", "LICENSE-noble-hashes.txt", "LICENSE-tweetnacl.txt"),
    "remote/src/vendor/protobuf-es-2.17.0": ("protobuf.js", "LICENSE"),
}

# The remote page uses the same cat mark as the console. Keep one canonical
# asset in the repository while exporting it at the remote page's URL.
ALIASES = {"remote/src/cat.svg": WEB / "frontend/assets/mumu-cat.svg"}


def export(output: Path) -> None:
    sources = {"LICENCE": WEB.parent / "LICENCE"}
    for folder, names in PUBLIC.items():
        for name in names:
            path = name if folder == "frontend" else f"{folder}/{name}"
            sources[path] = WEB / folder / name
    sources.update(ALIASES)
    for source in sources.values():
        if source.resolve(strict=True) != source or not source.is_file():
            raise ValueError(f"Expected a regular source file: {source}")

    output.mkdir(parents=True, exist_ok=False)
    hashes = []
    for path, source in sorted(sources.items()):
        destination = output / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        data = source.read_bytes()
        destination.write_bytes(data)
        hashes.append(f"{hashlib.sha256(data).hexdigest()}  {path}\n")
    (output / "SHA256SUMS").write_bytes("".join(hashes).encode("utf-8"))
    print(f"Exported {len(sources)} files and SHA256SUMS")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New directory for the console and /remote/")
    try:
        export(parser.parse_args().output)
    except (OSError, ValueError) as error:
        parser.error(str(error))
