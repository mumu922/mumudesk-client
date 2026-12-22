"""Remove local absolute source prefixes embedded in Flutter AOT artifacts."""
from pathlib import Path
import argparse


def sanitize(root: Path, prefix: str) -> int:
    source = ("file:///" + prefix.replace("\\", "/").rstrip("/") + "/").encode()
    replacement = b"file:///MuMuDesk/"
    if len(replacement) > len(source):
        raise ValueError("replacement must not be longer than the source prefix")
    padded = replacement + b"\0" * (len(source) - len(replacement))
    changed = 0
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        data = path.read_bytes()
        if source not in data:
            continue
        path.write_bytes(data.replace(source, padded))
        changed += 1
    return changed


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--prefix", required=True)
    args = parser.parse_args()
    print(f"sanitized_files={sanitize(args.root, args.prefix)}")
