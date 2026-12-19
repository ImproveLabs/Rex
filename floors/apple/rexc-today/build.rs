//! rexc-apple-fixture links the RexcAppleFixture dylib, but a dependency's rpath does not reach this binary.
fn main() {
    let dir = std::path::PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap())
        .join("../../../rexc-apple/.build/release");
    if let Ok(canon) = dir.canonicalize() {
        println!("cargo:rustc-link-arg=-Wl,-rpath,{}", canon.display());
    }
}
