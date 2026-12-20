# MuMuDesk compatibility fork of gtk-rs/glib 0.18.5

Source: crates.io glib 0.18.5. The upstream fix for GHSA-wrw7-89jp-8q8g is applied locally in `src/variant_iter.rs`: the variadic `g_variant_get_child` out-parameter is passed as `&mut p` instead of mutating through `&p`.

The crate version remains 0.18.5 to satisfy the existing GTK3 stack (`gtk 0.18` / `glib-sys 0.18`). This is a source fork, not a claim that the GTK3 dependency graph has migrated to glib 0.20. Revisit when the project migrates GTK3 to GTK4.
