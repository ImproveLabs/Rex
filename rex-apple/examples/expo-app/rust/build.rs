//! Scans the module's Swift sources (`../module/ios`) with `rex-apple-scan` and regenerates
//! `src/generated.rs`, so a new `@RexModule` there is callable from Rust with no list edited.
//! `REX_APPLE_SCAN` is the scanner binary (expo-app.mjs builds it for the host). Only the files at
//! the top of `module/ios` are scanned: `module/ios/NotForRust` holds a Rex module that this library
//! leaves out, to show that the linker strips the vtable of a module Rust doesn't use.
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let manifest_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let sources = manifest_dir.join("../module/ios").canonicalize().unwrap();
    let scanner = std::env::var("REX_APPLE_SCAN").expect("REX_APPLE_SCAN: the rex-apple-scan binary");
    let mut files: Vec<PathBuf> = std::fs::read_dir(&sources)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|e| e == "swift"))
        .collect();
    files.sort();
    let output = Command::new(&scanner).args(&files).output().expect("rex-apple-scan");
    assert!(output.status.success(), "rex-apple-scan failed: {}", String::from_utf8_lossy(&output.stderr));
    let manifest = String::from_utf8(output.stdout).unwrap();
    std::fs::write(PathBuf::from(std::env::var("OUT_DIR").unwrap()).join("manifest.json"), &manifest).unwrap();
    let check = std::env::var("REX_APPLE_CHECK").is_ok_and(|v| v == "1");
    match rex_codegen::sync(&[&manifest], &manifest_dir.join("src/generated.rs"), check) {
        Ok(true) => println!("cargo:warning=regenerated src/generated.rs from the Swift source"),
        Ok(false) => {}
        Err(error) => panic!("{error}"),
    }
    println!("cargo:rerun-if-changed={}", sources.display());
    println!("cargo:rerun-if-env-changed=REX_APPLE_SCAN");
    println!("cargo:rerun-if-env-changed=REX_APPLE_CHECK");
}
