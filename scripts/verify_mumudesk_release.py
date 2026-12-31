"""Validate Windows build outputs before generating the downloadable manifest."""
import argparse
import base64
import hashlib
from pathlib import Path
import re
import subprocess

import build
from res.msi.mumudesk import verify_executable, verify_msi


def verify_metadata(version, commit, dist):
    build.assert_product_version_consistency(version)
    status = subprocess.check_output(
        ["git", "-c", "submodule.recurse=false", "status", "--porcelain",
         "--untracked-files=all", "--ignore-submodules=none"],
        text=True,
    )
    if status.strip():
        raise ValueError(
            f"release verification requires a clean worktree; unexpected files: {status[:1000]}"
        )
    if any(not row.startswith(" ") for row in subprocess.check_output(
            ["git", "submodule", "status", "--recursive"], text=True).splitlines()):
        raise ValueError("release verification requires pinned submodules")
    if commit != subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip():
        raise ValueError("MUMUDESK_BUILD_COMMIT differs from the checked-out commit")
    cmake = Path("flutter/windows/flutter/ephemeral/generated_config.cmake").read_text(encoding="utf-8")
    defines = re.search(r'"DART_DEFINES=([^"]*)"', cmake)
    expected = f"MUMUDESK_PRODUCT_VERSION={version}"
    values = [] if not defines else [
        base64.b64decode(value).decode() for value in defines[1].split(",")
    ]
    if [value for value in values if value.startswith("MUMUDESK_PRODUCT_VERSION=")] != [expected]:
        raise ValueError("Missing or conflicting Flutter product version")
    if version.encode() not in (dist / "data/app.so").read_bytes():
        raise ValueError("Flutter AOT does not contain the selected version")
    rs = Path("src/version.rs").read_text(encoding="utf-8")
    constants = dict(re.findall(r'pub const (\w+): &str = "([^"]*)";', rs))
    date = constants.get("BUILD_DATE", "")
    if (constants.get("PRODUCT_VERSION") != version or constants.get("BUILD_COMMIT") != commit
            or not re.fullmatch(r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}", date)):
        raise ValueError("The native updater has different or incomplete build metadata")
    binary = (dist / "librustdesk.dll").read_bytes()
    if any(value.encode() not in binary for value in (version, commit, date)):
        raise ValueError("The packaged DLL does not match the generated build metadata")
    print(f"Verified Flutter + native build: {version} {commit} {date} (UTC+8)")


def verify_release(tag, dist, stage):
    version = build.get_version()
    if tag != f"v{version}":
        raise ValueError(f"Release tag {tag} does not match MUMUDESK_VERSION {version}")
    verify_metadata(version, build.resolve_build_commit(), dist)
    for name in ("desktop_multi_window_plugin.dll", "dylib_virtual_display.dll", "SDL3.dll",
                 "OpenSSH/ssh.exe", "OpenSSH/libcrypto.dll", "licenses/LibreSSL.txt",
                 "WindowInjection.dll", "usbmmidd_v2/usbmmIdd.inf", "usbmmidd_v2/License.txt",
                 "drivers/RustDeskPrinterDriver/RustDeskPrinterDriver.inf", "printer_driver_adapter.dll",
                 "drivers/ViGEmBus_1.22.0_x64_x86_arm64.exe", "drivers/USBip-0.9.8.1-x64.exe",
                 "drivers/usbipd-win_5.3.0_x64.msi", "licenses/AGPL-3.0.txt"):
        if not (dist / name).is_file() or not (dist / name).stat().st_size:
            raise ValueError(f"Missing release component: {name}")
    stem = f"MuMuDesk-{version}-windows-x86_64"
    installer = stage / f"{stem}-install.msi"
    portable = stage / f"{stem}-portable.exe"
    sums = stage / "SHA256SUMS.txt"
    if set(stage.iterdir()) - {sums} != {installer, portable}:
        raise ValueError("Expected only the versioned MSI and portable executable")
    verify_executable(dist / "MuMuDesk.exe", version)
    verify_executable(portable, version)
    properties = verify_msi(installer, version, sum(p.is_file() for p in dist.rglob("*")))
    for key in ("ProductName", "Manufacturer", "ProductVersion", "UpgradeCode", "MUMUDESK_PRODUCT_VERSION"):
        print(f"{key}={properties[key]}")
    lines = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n"
                    for path in (installer, portable))
    if sums.exists():
        if sums.read_text(encoding="ascii") != lines:
            raise ValueError("Existing SHA256SUMS.txt differs from release files")
    else:
        with sums.open("x", encoding="ascii", newline="\n") as manifest:
            manifest.write(lines)
    print(lines, end="")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--dist", type=Path, required=True)
    parser.add_argument("--stage", type=Path, required=True)
    args = parser.parse_args()
    verify_release(args.tag, args.dist, args.stage)
