# MuMuDesk Windows compile and component evidence — 2026-12-20

This file records commands actually run on the local Windows host. It is component/build evidence only, not a two-machine acceptance report.

## Toolchain

- Rust: `rustc 1.89.0 (29483883e 2025-08-04)`
- LLVM: `23.1.7`, `C:\Program Files\LLVM\bin\libclang.dll`
- Vcpkg: isolated `C:\Users\Administrator\AppData\Local\Temp\mumu-win-accept-01a284f5\vcpkg-9e593bb18ea69cc5095e012465dcd675a822ed0d`
- Vcpkg triplet: `x64-windows-static`
- Installed native packages for this check: `opus`, `libvpx`, `libyuv`, `aom`

## Rust

The Windows host also completed the full library build used by the debug
Flutter client at 2026-12-20 09:40 UTC. It used the isolated target directory
and did not start the resulting client.

```text
cargo build --locked --offline --lib --features flutter,hwcodec,vram
exit 0
rustdesk lib finished dev profile with 15 existing warnings
```

The directory tests ran in the same full-feature target.

```text
cargo test --lib --no-default-features mumudesk::relay::directory::tests:: -- --nocapture
running 3 tests
...eligible_additional_official_node_can_win_and_contributors_require_opt_in ... ok
...pinned_directory_key_accepts_signed_snapshot_independently_of_hbbs ... ok
...signed_directory_denies_tampering_and_honors_expiry_and_revocation ... ok
test result: ok. 3 passed; 0 failed
```

The broader filtered test set had 7 passed and one unrelated Windows temporary-directory permission cleanup failure. The failure was in `protected_directory_enforces_creator_permissions`, after the test body, and is not part of the directory verifier.

```text
cargo check --lib --features flutter
exit 101
E0583: src/bridge_generated.rs is missing
E0277: EventToUI does not implement IntoIntoDart
```

`flutter build windows --debug --no-pub` then completed in 94.4 seconds.
The output was `flutter/build/windows/x64/runner/Debug/MuMuDesk.exe`, version
1.1.1. This is a debug build only. It was not installed or connected to a
remote device.

## Web and backend components

```text
node --test web/remote/test/*.mjs
32 passed, 0 failed

python -m unittest discover -s web/backend/tests -q
20 passed, 0 failed
```

These runs cover local protocol/component behavior. They do not prove Lux gateway interoperability, a browser-to-Windows session, a real authorization prompt, or two-machine screenshots.

The exact full-build output and hashes are retained in
`Downloads/MuMuDesk-20261220-local/rust-full.log`, `windows-build.log`, and
`debug-hashes.txt`. The warnings are pre-existing and are not reported as
cleared.

The independent virtual-display crate was also checked against the local Windows MSVC target with its lockfile.

```text
cargo check --manifest-path libs\virtual_display\Cargo.toml --target x86_64-pc-windows-msvc --locked
exit 0
Finished dev profile [unoptimized + debuginfo] in 57.87s
```

This is a crate compile check, not a packaged Flutter client or a two-machine test.

An isolated protocol-fixture attempt was stopped because the disposable copy
did not contain the generated crate version module required by the fixture
(`E0425`, `E0432`, `E0583`). No client process was started and no production
endpoint was contacted. It is recorded as a failed local fixture, not as a
feature acceptance result.
