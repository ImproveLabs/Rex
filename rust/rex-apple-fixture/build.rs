//! Builds the Swift side of the fixture (`rex-apple/`: the `RexAppleFixture` dylib and the scanner),
//! scans the Swift sources and regenerates `src/generated.rs` from the manifest. A new
//! `@RexModule` file in `Sources/RexAppleFixture` therefore needs no edit anywhere to be callable
//! from Rust. With `REX_APPLE_CHECK=1` (CI), a generated file that is out of date fails the build
//! instead of being rewritten. First it writes the Swift of the types that Rust declares (`src/inventory_types.rs`),
//! which the `Inventory` module uses, and their Rust codec (`src/inventory_types_rex.rs`).
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let manifest_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let swift_package = manifest_dir.join("../../rex-apple").canonicalize().unwrap();
    let configuration = if std::env::var("PROFILE").unwrap() == "release" { "release" } else { "debug" };
    let configuration = std::env::var("REX_APPLE_SWIFT_CONFIGURATION").unwrap_or(configuration.to_string());
    let check = std::env::var("REX_APPLE_CHECK").is_ok_and(|v| v == "1");

    let declared_types = rex_codegen::sync_rust_types(
        &manifest_dir.join("src/inventory_types.rs"),
        &swift_package.join("Sources/RexAppleFixture/InventoryTypes.swift"),
        &manifest_dir.join("src/inventory_types_rex.rs"),
        "crate::inventory_types",
        check,
    )
    .unwrap_or_else(|error| panic!("{error}"));

    for product in ["RexAppleFixture", "rex-apple-scan"] {
        let status = Command::new("swift")
            .args(["build", "-c", &configuration, "--product", product])
            .current_dir(&swift_package)
            .status()
            .expect("swift build");
        assert!(status.success(), "swift build --product {product} failed");
    }
    let build_dir = swift_package.join(".build").join(&configuration);
    // `REX_APPLE_FIXTURE_LIB_DIR` links another build of the same Swift source: `scripts/check-expo.mjs`
    // builds it with expo-modules-core (a stand-in), and sets `--cfg rex_expo` for the tests that
    // drive its JavaScript side.
    let library_dir = std::env::var("REX_APPLE_FIXTURE_LIB_DIR").map(PathBuf::from).unwrap_or(build_dir.clone());
    let sources = swift_package.join("Sources/RexAppleFixture");

    let output = Command::new(build_dir.join("rex-apple-scan")).arg(&sources).output().expect("rex-apple-scan");
    assert!(output.status.success(), "rex-apple-scan failed: {}", String::from_utf8_lossy(&output.stderr));
    let manifest = String::from_utf8(output.stdout).unwrap();
    std::fs::write(PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("manifest.json"), &manifest).unwrap();

    let declared = rex_codegen::Declared { path: "crate::inventory_types", types: &declared_types };
    match rex_codegen::sync_with(&[&manifest], &manifest_dir.join("src/generated.rs"), check, &declared) {
        Ok(true) => println!("cargo:warning=regenerated src/generated.rs from the Swift source"),
        Ok(false) => {}
        Err(error) => panic!("{error}"),
    }

    println!("cargo:rustc-link-search=native={}", library_dir.display());
    println!("cargo:rustc-link-lib=dylib=RexAppleFixture");
    println!("cargo:rustc-link-arg=-Wl,-rpath,{}", library_dir.display());
    println!("cargo:rustc-check-cfg=cfg(rex_expo)");
    if std::env::var("REX_APPLE_FIXTURE_LIB_DIR").is_ok() {
        println!("cargo:rustc-cfg=rex_expo");
        // The modules that exist only with expo-modules-core (a `Module` subclass), scanned and generated the same way.
        let expo_sources = swift_package.join("scripts/check-expo/fixture");
        let output =
            Command::new(build_dir.join("rex-apple-scan")).arg(&expo_sources).output().expect("rex-apple-scan");
        assert!(output.status.success(), "rex-apple-scan failed: {}", String::from_utf8_lossy(&output.stderr));
        let generated = rex_codegen::generate(&[&String::from_utf8(output.stdout).unwrap()]).unwrap();
        // Included into a module, which can't take the file's inner attributes.
        let generated: String =
            generated.lines().filter(|line| !line.starts_with("#![")).map(|line| format!("{line}\n")).collect();
        std::fs::write(PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("expo_generated.rs"), generated).unwrap();
        println!("cargo:rerun-if-changed={}", expo_sources.display());
    }
    println!("cargo:rerun-if-env-changed=REX_APPLE_FIXTURE_LIB_DIR");
    println!("cargo:rerun-if-changed={}", sources.display());
    println!("cargo:rerun-if-changed={}", manifest_dir.join("src/inventory_types.rs").display());
    println!("cargo:rerun-if-changed={}", swift_package.join("Sources/RexCore").display());
    println!("cargo:rerun-if-changed={}", swift_package.join("Sources/RexMacrosCore").display());
    println!("cargo:rerun-if-env-changed=REX_APPLE_CHECK");
    println!("cargo:rerun-if-env-changed=REX_APPLE_SWIFT_CONFIGURATION");
    // The fixture's Swift language mode (`rex-apple/Package.swift`), which `swift build` reads from the environment.
    println!("cargo:rerun-if-env-changed=REX_SWIFT_LANGUAGE_MODE");
}
