//! Writes the Kotlin of the types this crate owns (`src/types.rs`) into a Gradle project the test app depends on
//! (`rex-test-extra`), and their Rust codec (`src/types_rex.rs`). With `REX_CHECK=1` (CI), an out-of-date generated
//! file fails the build instead.
use std::path::PathBuf;

fn main() {
    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let types = crate_dir.join("src/types.rs");
    println!("cargo:rerun-if-changed={}", types.display());
    println!("cargo:rerun-if-env-changed=REX_CHECK");
    let check = std::env::var("REX_CHECK").is_ok_and(|v| v == "1");
    rex_codegen::sync_kotlin_types(
        &types,
        &crate_dir.join("../../android/rex-test-extra/src/main/kotlin/rex/extra/shared/SharedTypes.kt"),
        "rex.extra.shared",
        &crate_dir.join("src/types_rex.rs"),
        "crate::types",
        check,
    )
    .unwrap_or_else(|error| panic!("{error}"));
}
