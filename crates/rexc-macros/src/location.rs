//! `#[rex::module]` is the crate's `src/rex.rs`. A span with no file (rust-analyzer) is accepted, and so is any file
//! outside that crate's `src/` tree: `tests/`, `examples/`, `benches/`, and generated code in `OUT_DIR`.

use std::path::{Path, PathBuf};

use proc_macro::TokenStream;

/// `Some(src/rex.rs)` when `path` is inside its crate's `src/` and is not that file.
pub(crate) fn misplaced(path: &Path) -> Option<PathBuf> {
    let root = crate_root(path)?;
    let src = root.join("src");
    if !path.starts_with(&src) {
        return None;
    }
    let expected = src.join("rex.rs");
    (path != expected).then_some(expected)
}

fn crate_root(path: &Path) -> Option<PathBuf> {
    let mut dir = path.parent()?;
    loop {
        if dir.join("Cargo.toml").is_file() {
            return Some(dir.to_path_buf());
        }
        dir = dir.parent()?;
    }
}

pub(crate) fn enforce(item: &TokenStream) -> Result<(), TokenStream> {
    let span = item.clone().into_iter().next().map(|token| token.span()).unwrap_or_else(proc_macro::Span::call_site);
    let Some(path) = span.local_file() else {
        return Ok(());
    };
    let Some(expected) = misplaced(&path) else {
        return Ok(());
    };
    let diagnostic =
        rex_decl::Diagnostic::new(rex_decl::codes::MODULE_FILE, span.into(), "#[rex::module] belongs in src/rex.rs")
            .help(format!("move this module to {}", expected.display()));
    Err(diagnostic.to_syn().to_compile_error().into())
}

#[cfg(test)]
mod tests {
    use super::misplaced;

    fn scratch(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("rex-module-file-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("src")).unwrap();
        std::fs::write(dir.join("Cargo.toml"), "[package]\nname = \"probe\"\nversion = \"0.0.0\"\n").unwrap();
        dir
    }

    #[test]
    fn only_the_crate_src_tree_must_be_rex_rs() {
        let root = scratch("tree");
        let rex = root.join("src/rex.rs");
        assert!(misplaced(&rex).is_none());
        let elsewhere = root.join("src/other.rs");
        assert_eq!(misplaced(&elsewhere).as_deref(), Some(rex.as_path()));
        assert_eq!(misplaced(&root.join("src/nested/mod.rs")).as_deref(), Some(rex.as_path()));
        for exempt in ["tests/probe.rs", "examples/probe.rs", "benches/probe.rs", "build.rs"] {
            assert!(misplaced(&root.join(exempt)).is_none(), "{exempt}");
        }
        let generated = root.join("target/debug/build/probe-hash/out/generated.rs");
        assert!(misplaced(&generated).is_none());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn a_path_with_no_crate_is_accepted() {
        let dir = std::env::temp_dir().join(format!("rex-module-file-none-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        assert!(misplaced(&dir.join("src/lib.rs")).is_none());
    }
}
