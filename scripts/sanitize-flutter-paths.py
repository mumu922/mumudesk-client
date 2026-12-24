"""Remove local absolute source prefixes embedded in release artifacts."""
from pathlib import Path
import argparse
import re


def _replace_padded(data: bytes, pattern: re.Pattern[bytes], replacement: bytes) -> bytes:
    def repl(match: re.Match[bytes]) -> bytes:
        if len(replacement) > len(match.group(0)):
            return match.group(0)
        return replacement + b"\0" * (len(match.group(0)) - len(replacement))

    return pattern.sub(repl, data)


def _replace_path_prefix(data: bytes, prefix: bytes, replacement: bytes) -> bytes:
    offset = 0
    changed = data
    while True:
        start = changed.find(prefix, offset)
        if start < 0:
            return changed
        end = start + len(prefix)
        while end < len(changed) and changed[end] not in b'\0\r\n"\'':
            end += 1
        match = changed[start:end]
        if len(replacement) <= len(match):
            changed = changed[:start] + replacement + b"\0" * (len(match) - len(replacement)) + changed[end:]
        offset = start + len(replacement)


def _replace_wide_path_prefix(data: bytes, prefix: bytes, replacement: bytes) -> bytes:
    offset = 0
    changed = data
    while True:
        start = changed.find(prefix, offset)
        if start < 0:
            return changed
        end = start + len(prefix)
        while end + 1 < len(changed) and changed[end:end + 2] != b"\0\0":
            end += 2
        match = changed[start:end]
        if len(replacement) <= len(match):
            changed = changed[:start] + replacement + b"\0" * (len(match) - len(replacement)) + changed[end:]
        offset = start + len(replacement)


def sanitize(root: Path, prefix: str | None = None, generic: bool = True) -> int:
    variants: list[tuple[bytes, bytes]] = []
    if prefix:
        normalized = prefix.replace("\\", "/").rstrip("/")
        variants.extend(
            [
                (("file:///" + normalized + "/").encode(), b"file:///MuMuDesk/"),
                ((normalized + "/").encode(), b"/MuMuDesk/"),
                ((normalized.replace("/", "\\") + "\\").encode(), b"\\MuMuDesk\\"),
            ]
        )
    prefixes = (
        (b"file:///C:/Users/", b"file:///MuMuDesk/"),
        (b"file:///D:/a/", b"file:///MuMuDesk/"),
        (b"C:/Users/", b"C:/MuMuDesk/"),
        (b"C:\\Users\\", b"C:\\MuMuDesk\\"),
        (b"D:/a/", b"C:/MuMuDesk/"),
        (b"D:\\a\\", b"C:\\MuMuDesk\\"),
        (b"C:/agent/", b"C:/MuMuDesk/"),
        (b"C:\\agent\\", b"C:\\MuMuDesk\\"),
        (b"C:/vcpkg/", b"C:/MuMuDesk/"),
        (b"C:\\vcpkg\\", b"C:\\MuMuDesk\\"),
        (b"/home/runner/", b"/MuMuDesk/"),
        (b"/workspace/", b"/MuMuDesk/"),
    ) if generic else ()
    wide_prefixes = (
        ("file:///C:/Users/", "file:///MuMuDesk/"),
        ("file:///D:/a/", "file:///MuMuDesk/"),
        ("C:/Users/", "C:/MuMuDesk/"),
        ("C:\\Users\\", "C:\\MuMuDesk\\"),
        ("D:/a/", "C:/MuMuDesk/"),
        ("D:\\a\\", "C:\\MuMuDesk\\"),
        ("C:/agent/", "C:/MuMuDesk/"),
        ("C:\\agent\\", "C:\\MuMuDesk\\"),
        ("C:/vcpkg/", "C:/MuMuDesk/"),
        ("C:\\vcpkg\\", "C:\\MuMuDesk\\"),
        ("/home/runner/", "/MuMuDesk/"),
        ("/workspace/", "/MuMuDesk/"),
    )
    wide_prefixes = [(source.encode("utf-16le"), replacement.encode("utf-16le"))
                     for source, replacement in wide_prefixes] if generic else []
    changed = 0
    paths = [root] if root.is_file() else root.rglob("*")
    for path in paths:
        if not path.is_file():
            continue
        data = path.read_bytes()
        updated = data
        for source, replacement in variants:
            if source not in updated:
                continue
            padded = replacement + b"\0" * (len(source) - len(replacement))
            updated = updated.replace(source, padded)
        for prefix, replacement in prefixes:
            updated = _replace_path_prefix(updated, prefix, replacement)
        for prefix, replacement in wide_prefixes:
            updated = _replace_wide_path_prefix(updated, prefix, replacement)
        if updated != data:
            path.write_bytes(updated)
            changed += 1
    return changed


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--prefix")
    parser.add_argument("--no-generic", action="store_true")
    args = parser.parse_args()
    print(f"sanitized_files={sanitize(args.root, args.prefix, not args.no_generic)}")
