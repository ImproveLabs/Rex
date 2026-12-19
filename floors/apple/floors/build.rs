//! Compiles swift/Floors.swift with `swiftc -O -wmo` into a static library and links it, so Rust calls each `@c`
//! function directly (a `bl`, no dylib stub).
use std::path::PathBuf;
use std::process::Command;

fn main() {
    let dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("swift");
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    let status = Command::new("xcrun")
        .args(["swiftc", "-O", "-wmo", "-parse-as-library", "-swift-version", "5"])
        .args(["-target", "arm64-apple-macosx26.0", "-module-name", "Floors"])
        .arg("-import-objc-header")
        .arg(dir.join("floors.h"))
        .args(["-emit-library", "-static", "-o"])
        .arg(out.join("libFloors.a"))
        .arg(dir.join("Floors.swift"))
        .status()
        .expect("swiftc");
    assert!(status.success(), "swiftc failed");
    let sdk = String::from_utf8(Command::new("xcrun").args(["--show-sdk-path"]).output().unwrap().stdout).unwrap();
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=Floors");
    println!("cargo:rustc-link-search=native={}/usr/lib/swift", sdk.trim());
    println!("cargo:rustc-link-lib=dylib=swiftCore");
    println!("cargo:rustc-link-lib=framework=Foundation");
    println!("cargo:rustc-link-lib=framework=CoreFoundation");
    println!("cargo:rustc-link-arg=-Wl,-rpath,/usr/lib/swift");
    println!("cargo:rerun-if-changed=swift");
}
