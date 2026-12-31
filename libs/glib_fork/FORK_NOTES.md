# MuMuDesk compatibility fork of gtk-rs/glib 0.18.5

Based on crates.io glib 0.18.5. The upstream GHSA-wrw7-89jp-8q8g fix in
`src/variant_iter.rs` declares the output pointer with `let mut p` and passes
`&mut p` to the variadic `g_variant_get_child`. Both changes match glib 0.20.0.

The crate version remains 0.18.5 to satisfy the existing GTK3 stack (`gtk 0.18` / `glib-sys 0.18`). This is a source fork, not a claim that the GTK3 dependency graph has migrated to glib 0.20. Revisit when the project migrates GTK3 to GTK4.
