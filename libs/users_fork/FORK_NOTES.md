# MuMuDesk users compatibility fork

This directory vendors the maintained `uzers` 0.12.2 source while retaining
the `users` package and crate name required by the Linux callers in this
workspace. The package is intentionally provided through the root Cargo path
patch so the vulnerable crates.io `users` 0.11.0 artifact is not resolved.

The source was obtained from the `uzers` 0.12.2 crate and kept under its MIT
license. API compatibility was checked against the current imports in
`libs/base` and `libs/hbb_common`. A Windows build and a Dependabot rescan are
still required before this is called fixed.
