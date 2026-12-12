//! Builds the Swift side of the fixture (`rex-apple/`: the `RexAppleFixture` dylib) and links it. The modules' Swift
//! Specs and types are generated from `src/declared.rs` by `rex-codegen generate` (REX.md, section 7).
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let manifest_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let swift_package = manifest_dir.join("../../rex-apple").canonicalize().unwrap();
    let configuration = if std::env::var("PROFILE").unwrap() == "release" { "release" } else { "debug" };
    let configuration = std::env::var("REX_APPLE_SWIFT_CONFIGURATION").unwrap_or(configuration.to_string());
    let status = Command::new("swift")
        .args(["build", "-c", &configuration, "--product", "RexAppleFixture"])
        .current_dir(&swift_package)
        .status()
        .expect("swift build");
    assert!(status.success(), "swift build --product RexAppleFixture failed");
    let build_dir = swift_package.join(".build").join(&configuration);
    // `REX_APPLE_FIXTURE_LIB_DIR` links another build of the same Swift source: `scripts/check-expo.mjs`
    // builds it with expo-modules-core (a stand-in), and sets `--cfg rex_expo` for the tests that
    // drive its JavaScript side.
    let library_dir = std::env::var("REX_APPLE_FIXTURE_LIB_DIR").map(PathBuf::from).unwrap_or(build_dir.clone());
    println!("cargo:rustc-link-search=native={}", library_dir.display());
    println!("cargo:rustc-link-lib=dylib=RexAppleFixture");
    println!("cargo:rustc-link-arg=-Wl,-rpath,{}", library_dir.display());
    println!("cargo:rustc-check-cfg=cfg(rex_expo)");
    if std::env::var("REX_APPLE_FIXTURE_LIB_DIR").is_ok() {
        println!("cargo:rustc-cfg=rex_expo");
    }
    println!("cargo:rerun-if-env-changed=REX_APPLE_FIXTURE_LIB_DIR");
    println!("cargo:rerun-if-changed={}", swift_package.join("Sources").display());
    println!("cargo:rerun-if-env-changed=REX_APPLE_SWIFT_CONFIGURATION");
    // The fixture's Swift language mode (`rex-apple/Package.swift`), which `swift build` reads from the environment.
    println!("cargo:rerun-if-env-changed=REX_SWIFT_LANGUAGE_MODE");
}
