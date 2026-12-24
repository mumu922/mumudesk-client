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
    patterns = (
        [
            (re.compile(rb"file:///([A-Za-z]:/Users/[^\x00\r\n\"']{1,260})"), b"file:///MuMuDesk/"),
            (re.compile(rb"[A-Za-z]:/Users/[^\x00\r\n\"']{1,260}"), b"C:/MuMuDesk/"),
            (re.compile(rb"[A-Za-z]:\\Users\\[^\x00\r\n\"']{1,260}"), b"C:\\MuMuDesk\\"),
            (re.compile(rb"[A-Za-z]:[/\\]agent[/\\][^\x00\r\n\"']{1,260}"), b"C:/MuMuDesk/"),
            (re.compile(rb"[A-Za-z]:[/\\](?:a|vcpkg)[/\\][^\x00\r\n\"']{1,260}"), b"C:/MuMuDesk/"),
            (re.compile(rb"/(?:home/runner|workspace)/[^\x00\r\n\"']{1,260}"), b"/MuMuDesk/"),
        ]
        if generic
        else []
    )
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
    wide_patterns = [
        (re.compile(re.escape(source.encode("utf-16le")) + rb"(?:[^\x00]\x00){1,260}"), replacement.encode("utf-16le"))
        for source, replacement in wide_prefixes
    ] if generic else []
    changed = 0
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        data = path.read_bytes()
        updated = data
        for source, replacement in variants:
            if source not in updated:
                continue
            padded = replacement + b"\0" * (len(source) - len(replacement))
            updated = updated.replace(source, padded)
        for pattern, replacement in patterns:
            updated = _replace_padded(updated, pattern, replacement)
        for pattern, replacement in wide_patterns:
            updated = _replace_padded(updated, pattern, replacement)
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
