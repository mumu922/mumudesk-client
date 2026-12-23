"""Windows version ordering shared by the MuMuDesk runner, packer and MSI."""
import re

_NUM = r"(?:0|[1-9][0-9]*)"
PRODUCT_VERSION_RE = re.compile(
    rf"(?P<base>{_NUM}\.{_NUM}\.{_NUM})(?:-(?P<channel>rc|beta)(?P<number>[1-9][0-9]*))?"
)


def windows_versions(version):
    match = PRODUCT_VERSION_RE.fullmatch(version)
    if not match:
        raise ValueError(f"Invalid MuMuDesk product version: {version!r}")
    major, minor, patch = map(int, match["base"].split("."))
    number = int(match["number"] or 0)
    if match["channel"] == "beta":
        if number > 499:
            raise ValueError("Beta sequence must be in 1..499")
        revision = number
    elif match["channel"] == "rc":
        if number > 398:
            raise ValueError("RC sequence must be in 1..398")
        revision = 600 + number
    else:
        revision = 999
    # Windows Installer compares only the first three components.
    build = patch * 1000 + revision
    if major > 255 or minor > 255 or patch * 1000 + 999 > 65535:
        raise ValueError(f"Version cannot reserve all MSI channels: {version}")
    return (major, minor, patch, revision), f"{major}.{minor}.{build}"
