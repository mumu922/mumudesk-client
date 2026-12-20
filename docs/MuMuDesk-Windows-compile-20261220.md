# MuMuDesk Windows compile and component evidence — 2026-12-20

This file records commands actually run on the local Windows host. It is component/build evidence only, not a two-machine acceptance report.

## Toolchain

- Rust: `rustc 1.89.0 (29483883e 2025-08-04)`
- LLVM: `23.1.7`, `C:\Program Files\LLVM\bin\libclang.dll`
- Vcpkg: `C:\Users\Administrator\vcpkg`
- Vcpkg triplet: `x64-windows-static`
- Installed native packages for this check: `opus`, `libvpx`, `libyuv`, `aom`

## Rust

The no-default-features check and the two directory tests were rerun on the
same Windows host at 2026-12-20 01:38 UTC with `VCPKG_ROOT` set to the pinned
local vcpkg installation. Both completed successfully with the existing
warning set.

```text
cargo check --lib --no-default-features
exit 0
rustdesk lib finished dev profile with 69 existing warnings
```

The two directory tests were run without the Flutter feature.

```text
cargo test --lib --no-default-features mumudesk::relay::directory::tests:: -- --nocapture
running 2 tests
...eligible_additional_official_node_can_win_and_contributors_require_opt_in ... ok
...signed_directory_denies_tampering_and_honors_expiry_and_revocation ... ok
test result: ok. 2 passed; 0 failed
```

The broader filtered test set had 7 passed and one unrelated Windows temporary-directory permission cleanup failure. The failure was in `protected_directory_enforces_creator_permissions`, after the test body, and is not part of the directory verifier.

```text
cargo check --lib --features flutter
exit 101
E0583: src/bridge_generated.rs is missing
E0277: EventToUI does not implement IntoIntoDart
```

The Flutter check is therefore not a complete Windows/Flutter build and no package was produced.

## Web and backend components

```text
node --test web/remote/test/*.mjs
21 passed, 0 failed

python -m unittest discover -s web/backend/tests -q
18 passed, 0 failed
```

These runs cover local protocol/component behavior. They do not prove Lux gateway interoperability, a browser-to-Windows session, a real authorization prompt, or two-machine screenshots.

The local Node/Web and Python backend suites were rerun after the local admin-device contract test at 2026-12-20 01:49 UTC. The exact compiler output is retained at `target/mumudesk-cargo-check-20261220-0138.log`; it ends with `Finished dev profile` and 69 existing warnings. The warnings are pre-existing and are not reported as cleared.

The independent virtual-display crate was also checked against the local Windows MSVC target with its lockfile.

```text
cargo check --manifest-path libs\virtual_display\Cargo.toml --target x86_64-pc-windows-msvc --locked
exit 0
Finished dev profile [unoptimized + debuginfo] in 57.87s
```

This is a crate compile check, not a packaged Flutter client or a two-machine test.
