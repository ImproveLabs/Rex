//! Rexc's sample crates declare their modules in Rust; each crate's `generated/` must be what the declarations produce
//! now. (Their canonical texts were proven equal to the class-first manifests' before those were retired.)

use rexc_codegen::project;
use std::path::Path;

fn crate_dir(name: &str) -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join(name)
}

#[test]
fn generated_folders_are_current() {
    for name in ["rexc-shared-types", "rexc-android-mocks", "rexc-apple-mocks"] {
        project::generate(&crate_dir(name).join("Cargo.toml"), true).unwrap();
    }
}

/// A union case of one named value crosses as that value (REXC.md 5.4), in both samples' declarations: no class-first
/// member reaches one, so its text is pinned here.
#[test]
fn a_case_of_one_named_value_is_that_value() {
    for name in ["rexc-android-mocks", "rexc-apple-mocks"] {
        let project = project::read(&crate_dir(name).join("Cargo.toml")).unwrap();
        let find = |n: &str| project.declarations.find(n);
        let text = rexc_decl::canonical::type_text(&rexc_decl::TypeRef::Named("Reach".into()), &find);
        assert_eq!(text, "Reach(Nowhere:tag|Start:bool|Span:Span{from:i32,to:i32})", "{name}");
    }
}
