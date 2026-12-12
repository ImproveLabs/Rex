//! Generates `src/generated.rs` from `swift.rex.json`: the manifest of three of the Swift fixture's modules
//! (`rex-apple/Sources/RexAppleFixture/Shapes.swift`, `MainThread.swift` and `Handles.swift`), checked in, so this crate needs no Swift
//! toolchain. `rex-apple/scripts/check-generation.mjs` checks it against a fresh scan. With `REX_CHECK=1`, a generated
//! file that is out of date fails the build instead of being rewritten.
use std::path::PathBuf;

fn main() {
    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let manifest = crate_dir.join("swift.rex.json");
    let text = std::fs::read_to_string(&manifest).unwrap_or_else(|e| panic!("{}: {e}", manifest.display()));
    let check = std::env::var("REX_CHECK").is_ok_and(|v| v == "1");
    match rex_codegen::sync(&[&text], &crate_dir.join("src/generated.rs"), check) {
        Ok(true) => println!("cargo:warning=regenerated src/generated.rs"),
        Ok(false) => {}
        Err(error) => panic!("{error}"),
    }
    println!("cargo:rerun-if-changed={}", manifest.display());
    println!("cargo:rerun-if-env-changed=REX_CHECK");
}
