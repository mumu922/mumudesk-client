"""Remove local absolute source prefixes embedded in Flutter AOT artifacts."""
from pathlib import Path
import argparse


def sanitize(root: Path, prefix: str) -> int:
    normalized = prefix.replace("\\", "/").rstrip("/")
    variants = {
        ("file:///" + normalized + "/").encode(): b"file:///MuMuDesk/",
        (normalized + "/").encode(): b"/MuMuDesk/",
        (normalized.replace("/", "\\") + "\\").encode(): b"\\MuMuDesk\\",
    }
    changed = 0
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        data = path.read_bytes()
        updated = data
        for source, replacement in variants.items():
            if source not in updated:
                continue
            if len(replacement) > len(source):
                raise ValueError("replacement must not be longer than the source prefix")
            padded = replacement + b"\0" * (len(source) - len(replacement))
            updated = updated.replace(source, padded)
        if updated != data:
            path.write_bytes(updated)
            changed += 1
    return changed


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--prefix", required=True)
    args = parser.parse_args()
    print(f"sanitized_files={sanitize(args.root, args.prefix)}")
