//! Scans both Swift targets of the example (`Sources/MacApp`, `Sources/MacAppModules`) with
//! `rex-apple-scan` and regenerates `src/generated.rs` from the manifest, so a new `@RexModule`
//! in either target is callable from Rust with no list edited. `REX_APPLE_SCAN` names the scanner
//! (`scripts/check-mac-app.mjs` builds it); without it, the build runs `swift build` for it.
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let example = crate_dir.join("..").canonicalize().unwrap();
    let rex_apple = example.join("../..").canonicalize().unwrap();
    let scanner = match std::env::var("REX_APPLE_SCAN") {
        Ok(path) => PathBuf::from(path),
        Err(_) => {
            let status = Command::new("swift")
                .args(["build", "--product", "rex-apple-scan"])
                .current_dir(&rex_apple)
                .status()
                .expect("swift build");
            assert!(status.success(), "swift build --product rex-apple-scan failed");
            rex_apple.join(".build/debug/rex-apple-scan")
        }
    };
    let sources = [example.join("Sources/MacApp"), example.join("Sources/MacAppModules")];
    let output = Command::new(&scanner).args(&sources).output().expect("rex-apple-scan");
    assert!(output.status.success(), "rex-apple-scan failed: {}", String::from_utf8_lossy(&output.stderr));
    let manifest = String::from_utf8(output.stdout).unwrap();
    std::fs::write(PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("manifest.json"), &manifest).unwrap();

    let check = std::env::var("REX_APPLE_CHECK").is_ok_and(|v| v == "1");
    match rex_codegen::sync(&[&manifest], &crate_dir.join("src/generated.rs"), check) {
        Ok(true) => println!("cargo:warning=regenerated src/generated.rs from the Swift source"),
        Ok(false) => {}
        Err(error) => panic!("{error}"),
    }
    for source in &sources {
        println!("cargo:rerun-if-changed={}", source.display());
    }
    println!("cargo:rerun-if-env-changed=REX_APPLE_SCAN");
    println!("cargo:rerun-if-env-changed=REX_APPLE_CHECK");
}
