//! Generates this module's Rust bindings with rex-codegen from the compile-time Rex manifest its Gradle build wrote
//! (`REX_MANIFEST`, set by the `cargoBuild<Variant>` task), into OUT_DIR. There is no checked-in copy: a Kotlin change
//! reaches Rust here.
use std::{env, fs, path::Path};

fn main() {
    println!("cargo:rerun-if-env-changed=REX_MANIFEST");
    let path =
        env::var("REX_MANIFEST").expect("REX_MANIFEST: build through Gradle (cargoBuildDebug / cargoBuildRelease)");
    println!("cargo:rerun-if-changed={path}");
    let manifest = fs::read_to_string(&path).unwrap_or_else(|e| panic!("{path}: {e}"));
    let bindings = rex_codegen::generate(&[&manifest]).unwrap_or_else(|e| panic!("rex-codegen: {e}"));
    fs::write(Path::new(&env::var("OUT_DIR").unwrap()).join("rex_bindings.rs"), bindings).unwrap();
}
