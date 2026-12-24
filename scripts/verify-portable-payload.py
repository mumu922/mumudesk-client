"""Compare the actual Brotli payload in the Windows launcher with the dist tree."""
import hashlib
from pathlib import Path
import re
import sys

import brotli


def verify(portable, dist):
    expected = {p.relative_to(dist).as_posix(): p for p in dist.rglob('*') if p.is_file()}
    data = portable.read_bytes()
    # An identifier may also occur as a string constant in the launcher.
    starts = list(re.finditer(rb'rustdesk(?=\x00\x00..\.[\\/])', data, re.S))
    if len(starts) != 1 or not expected:
        raise ValueError('Missing or ambiguous embedded file list')
    pos = starts[0].end()
    count = 0
    while not data.startswith(b'rustdesk', pos):
        length = int.from_bytes(data[pos:pos+4], 'big')
        pos += 4
        name = data[pos:pos+length].decode('utf-8').replace('\\', '/')
        pos += length
        path = expected.pop(name.removeprefix('./'), None)
        if path is None:
            raise ValueError(f'Unexpected or duplicate entry: {name!r}')
        size = int.from_bytes(data[pos:pos+4], 'big')
        pos += 4
        raw = brotli.decompress(data[pos:pos+size])
        pos += size
        if raw != path.read_bytes() or hashlib.md5(raw).hexdigest().encode() != data[pos:pos+32]:
            raise ValueError(f'Portable payload mismatch: {name}')
        pos += 32
        count += 1
    if expected or not data.startswith((b'rustdesk.\\MuMuDesk.exe', b'rustdesk./MuMuDesk.exe'), pos):
        raise ValueError('Incomplete portable payload or wrong launch command')
    print(f'Portable content matches dist, files={count}, entry=MuMuDesk.exe')


if __name__ == '__main__':
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
