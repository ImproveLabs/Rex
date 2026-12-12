//! Rex's sample crates declare their modules in Rust (converted from the class-first manifests, which the Kotlin and
//! Swift fixtures still produce). Every member's canonical text, worked out from the declaration, must equal what the
//! class-first manifest gives for the same member, and each crate's `generated/` must be what the declarations
//! produce now.

use rex_codegen::model::{self, Ty};
use rex_codegen::project;
use rex_codegen::spec::{self, Crate};
use std::path::Path;

fn crate_dir(name: &str) -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join(name)
}

/// Compares every member of the manifests with the crate's declaration of it; returns how many it compared.
fn same_texts(name: &str, manifests: &[&str]) -> usize {
    let project = project::read(&crate_dir(name).join("Cargo.toml")).unwrap();
    let dependencies: Vec<_> =
        project.dependencies.iter().map(|d| (&d.declarations, d.kotlin_package.as_deref().unwrap_or(""))).collect();
    let placed = std::collections::BTreeMap::new();
    let krate = Crate {
        name: &project.name,
        declarations: &project.declarations,
        files: &project.files,
        kotlin_types_package: project.kotlin_package.as_deref().unwrap_or(""),
        dependencies: &dependencies,
        placed: &placed,
    };
    let mut compared = 0;
    for path in manifests {
        let manifest = model::read(&std::fs::read_to_string(crate_dir(name).join(path)).unwrap()).unwrap();
        for module in &manifest.modules {
            let declared = project.declarations.modules.iter().find(|m| m.js_name == module.js_name).unwrap();
            let find = |js: &str| {
                declared.members.iter().find(|m| m.js_name == js).unwrap_or_else(|| panic!("{}.{js}", module.js_name))
            };
            let mut check = |what: String, old: String, new: String| {
                assert_eq!(new, old, "{}.{what}", module.js_name);
                compared += 1;
            };
            for f in &module.functions {
                check(
                    f.js_name.clone(),
                    rex_codegen::function_canonical(f, &manifest),
                    spec::pins(&krate, find(&f.js_name)).0.text,
                );
            }
            for p in &module.properties {
                let (getter, setter) = spec::pins(&krate, find(&p.js_name));
                check(p.js_name.clone(), format!("()->{}", rex_codegen::canonical(&p.ty, &manifest)), getter.text);
                if p.setter.is_some() {
                    check(
                        format!("set:{}", p.js_name),
                        format!("({})->()", rex_codegen::canonical(&p.ty, &manifest)),
                        setter.unwrap().text,
                    );
                }
            }
            for e in &module.events {
                let old = if e.payload == Ty::Unit {
                    "()".to_string()
                } else {
                    rex_codegen::canonical(&e.payload, &manifest)
                };
                check(e.js_name.clone(), old, spec::pins(&krate, find(&e.js_name)).0.text);
            }
        }
    }
    compared
}

#[test]
fn android_samples_keep_their_canonical_texts() {
    let compared = same_texts(
        "rex-android-mocks",
        &[
            "../../android/rex-test/manifest/rex-test.scan-exports.json",
            "../../android/rex-android-extra/manifest/rex-android-extra.scan-exports.json",
        ],
    );
    assert!(compared > 100, "{compared}");
}

#[test]
fn apple_samples_keep_their_canonical_texts() {
    assert!(same_texts("rex-apple-mocks", &["swift.rex.json"]) > 20);
}

#[test]
fn generated_folders_are_current() {
    for name in ["rex-shared-types", "rex-android-mocks", "rex-apple-mocks"] {
        project::generate(&crate_dir(name).join("Cargo.toml"), true).unwrap();
    }
}

/// A union case of one named value crosses as that value (REX.md 5.4), in both samples' declarations: no class-first
/// member reaches one, so its text is pinned here.
#[test]
fn a_case_of_one_named_value_is_that_value() {
    for name in ["rex-android-mocks", "rex-apple-mocks"] {
        let project = project::read(&crate_dir(name).join("Cargo.toml")).unwrap();
        let find = |n: &str| project.declarations.find(n);
        let text = rex_decl::canonical::type_text(&rex_decl::TypeRef::Named("Reach".into()), &find);
        assert_eq!(text, "Reach(Nowhere:tag|Start:bool|Span:Span{from:i32,to:i32})", "{name}");
    }
}
