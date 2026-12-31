"""Remove local absolute source prefixes embedded in release artifacts."""
from pathlib import Path
import argparse
import re


def _mask_prefix(data: bytes, source: str) -> bytes:
    # Rust &str and AOT strings are length-delimited, not C strings. Never walk
    # to a NUL or change offsets, string lengths, or the following constant.
    for encoding in ('utf-8', 'utf-16le'):
        token = source.encode(encoding)
        if token not in data:
            continue
        unit = '.'.encode(encoding)
        if len(token) % len(unit):
            raise ValueError('Misaligned path prefix')
        replacement = unit * (len(token) // len(unit) - 1) + '/'.encode(encoding)
        data = data.replace(token, replacement)
    return data


def sanitize(root: Path, prefix: str | None = None, generic: bool = True) -> int:
    if not root.exists():
        raise FileNotFoundError(root)
    prefixes = []
    if prefix:
        normalized = prefix.replace('\\', '/').rstrip('/') + '/'
        prefixes.extend(['file:///' + normalized, normalized, normalized.replace('/', '\\')])
    if generic:
        prefixes.extend(['/home/runner/', '/workspace/', 'C:/hostedtoolcache/', 'C:\\hostedtoolcache\\'])
        for directory in ('C:/Users/', 'D:/a/', 'C:/agent/', 'C:/vcpkg/'):
            prefixes.extend(['file:///' + directory, directory, directory.replace('/', '\\')])
    changed = 0
    for path in ([root] if root.is_file() else root.rglob('*')):
        if not path.is_file():
            continue
        data = updated = path.read_bytes()
        if prefix:
            for source in prefixes[:3]:
                updated = _mask_prefix(updated, source)
        if generic:
            # Match the account name even in unaligned UTF-16LE data.
            ascii_pattern = rb'(?:file:///)?(?:[A-Z]:[\\/]Users|D:[\\/]a)[\\/][\w.~ \x80-\xff-]+[\\/]'
            wide_pattern = rb'(?:f\0i\0l\0e\0:\0/\0/\0/\0)?(?:[A-Z]\0:\0[\\/]\0U\0s\0e\0r\0s\0|D\0:\0[\\/]\0a\0)[\\/]\0(?:[\w.~ -]\0|.[\x01-\xff])+[\\/]\0'
            for pattern, encoding in [(ascii_pattern, 'ascii'), (wide_pattern, 'utf-16le')]:
                if b':' not in updated:
                    continue
                # Work on bytes directly so a non-ASCII account name cannot
                # change the size of an embedded string or break decoding.
                slash = '/'.encode(encoding)
                updated = re.sub(pattern, lambda m: '.'.encode(encoding) *
                                 (len(m[0]) // len(slash) - 1) + slash, updated, flags=re.I)
            for source in prefixes[3 if prefix else 0:]:
                updated = _mask_prefix(updated, source)
        if updated != data:
            if data[:2] == b'MZ':
                offset = int.from_bytes(data[60:64], 'little')
                if data[offset:offset + 4] != b'PE\0\0':
                    raise ValueError(f'Invalid PE header: {path}')
                magic = int.from_bytes(data[offset + 24:offset + 26], 'little')
                certificate = offset + 24 + (112 if magic == 0x20b else 96) + 4 * 8
                if any(data[certificate:certificate + 8]):
                    raise ValueError(f'Refusing to modify a signed PE: {path}')
            if len(data) != len(updated):
                raise ValueError(f'Size changed: {path}')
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
