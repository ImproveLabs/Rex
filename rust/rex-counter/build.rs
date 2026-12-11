//! Generates `src/generated.rs` from both platforms' manifests, keeping only `Adder`: the Swift fixture's scan
//! (checked in as `adder.apple.json`, refreshed by rex-apple-fixture's build) and Android's merged manifest
//! (android/rex-test). The two declarations must agree, or generation fails naming both.
use std::path::PathBuf;

fn main() {
    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let apple = crate_dir.join("adder.apple.json");
    let android = crate_dir.join("../../android/rex-test/manifest/rex-test.scan-exports.json");
    let read = |path: &PathBuf| std::fs::read_to_string(path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    let generated = rex_codegen::generate_modules(&[&read(&apple), &read(&android)], Some(&["Adder"]))
        .unwrap_or_else(|e| panic!("{e}"));
    let check = std::env::var("REX_CHECK").is_ok_and(|v| v == "1");
    match rex_codegen::write_generated(generated, &crate_dir.join("src/generated.rs"), check) {
        Ok(true) => println!("cargo:warning=regenerated src/generated.rs"),
        Ok(false) => {}
        Err(error) => panic!("{error}"),
    }
    println!("cargo:rerun-if-changed={}", apple.display());
    println!("cargo:rerun-if-changed={}", android.display());
    println!("cargo:rerun-if-env-changed=REX_CHECK");
}
