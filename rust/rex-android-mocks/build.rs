//! Generates `src/generated/` from the Kotlin test modules' manifests (`android/rex-test` and
//! `android/rex-android-extra`, checked in), so this crate needs no JVM, Gradle or Android toolchain. With
//! `REX_CHECK=1`, a generated file that is out of date fails the build instead of being rewritten.
use std::path::PathBuf;

fn main() {
    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let android = crate_dir.join("../../android");
    let check = std::env::var("REX_CHECK").is_ok_and(|v| v == "1");
    for (manifest, out) in [
        ("rex-test/manifest/rex-test.scan-exports.json", "rex_test.rs"),
        ("rex-android-extra/manifest/rex-android-extra.scan-exports.json", "extra.rs"),
    ] {
        let manifest = android.join(manifest);
        println!("cargo:rerun-if-changed={}", manifest.display());
        let json = std::fs::read_to_string(&manifest).unwrap_or_else(|e| panic!("{}: {e}", manifest.display()));
        match rex_codegen::sync(&[&json], &crate_dir.join("src/generated").join(out), check) {
            Ok(true) => println!("cargo:warning=regenerated src/generated/{out}"),
            Ok(false) => {}
            Err(error) => panic!("{error}"),
        }
    }
    println!("cargo:rerun-if-env-changed=REX_CHECK");
}
