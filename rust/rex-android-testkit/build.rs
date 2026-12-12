//! Generates the Rust bindings of the Kotlin test modules from their checked-in manifests (what the compiler plugin
//! wrote, merged by `./gradlew :rex-test:mergeRexManifests`) with rex-codegen, into `src/generated/`, which is
//! checked in. First it writes the Rust codec (`src/changes_rex.rs`) of the types that Rust declares
//! (`src/changes.rs`), which the `Changes` module uses; their Kotlin is rex-codegen's from rex-android-mocks, and the
//! types they use from `rex-shared-types` are that crate's. With `REX_CHECK=1` (CI), a generated file that is out of date fails the build instead of being
//! rewritten.
use std::path::PathBuf;

fn main() {
    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let android = crate_dir.join("../../android");
    let check = std::env::var("REX_CHECK").is_ok_and(|v| v == "1");
    let changes = crate_dir.join("src/changes.rs");
    println!("cargo:rerun-if-changed={}", changes.display());
    // Types `rex-shared-types` owns: it writes their Kotlin and codec, and this crate uses them as they are.
    let shared = crate_dir.join("../rex-shared-types/src/types.rs");
    println!("cargo:rerun-if-changed={}", shared.display());
    let used = [rex_codegen::UsedTypes {
        source: &shared,
        path: "rex_shared_types::types",
        kotlin_package: "rex.extra.shared",
    }];
    let types = rex_codegen::read_rust_types_using(&[(&changes, "crate::changes")], &used)
        .unwrap_or_else(|error| panic!("{error}"));
    rex_codegen::write_generated(types.rust_impls("crate"), &crate_dir.join("src/changes_rex.rs"), check)
        .unwrap_or_else(|error| panic!("{error}"));
    let declared = rex_codegen::Declared { path: "crate::changes", types: &types };
    for (manifest, out) in [
        ("rex-test/manifest/rex-test.scan-exports.json", "rex_test_app.rs"),
        ("rex-android-extra/manifest/rex-android-extra.scan-exports.json", "rex_android_extra.rs"),
    ] {
        let manifest = android.join(manifest);
        println!("cargo:rerun-if-changed={}", manifest.display());
        let json = std::fs::read_to_string(&manifest).unwrap_or_else(|e| panic!("{}: {e}", manifest.display()));
        match rex_codegen::sync_with(&[&json], &crate_dir.join("src/generated").join(out), check, &declared) {
            Ok(true) => println!("cargo:warning=regenerated src/generated/{out}"),
            Ok(false) => {}
            Err(error) => panic!("{error}"),
        }
    }
    println!("cargo:rerun-if-env-changed=REX_CHECK");
}
