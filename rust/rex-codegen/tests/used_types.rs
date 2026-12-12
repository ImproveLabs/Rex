//! Types another crate owns, used by this crate's types and modules (`RustTypes::parse_files_using`,
//! `rex_codegen::UsedTypes`): this crate writes Swift, Kotlin and codec impls for its own types only, its Kotlin imports
//! the used ones from the owner's package, and the bindings import them from the owner's path. `rust/rex-shared-types`
//! and `rust/rex-android-testkit` run this through Kotlin and back.
use rex_codegen::{RustTypes, TypesFile};

const SHARED: &str = "/// Where.\npub struct Placement {\n    pub x: f64,\n    pub anchor: Anchor,\n}\n\npub enum Anchor {\n    Room,\n    Window(i32),\n}\n";
const OWN: &str = "use shared::types::{Anchor, Placement};\n\npub enum Change {\n    Moved(Placement),\n    Docked { to: Anchor, from: Option<Anchor> },\n    Closed,\n}\n";

fn types() -> RustTypes {
    RustTypes::parse_files_using(
        &[TypesFile { name: "changes.rs", path: "crate::changes", source: OWN }],
        &[(TypesFile { name: "shared/types.rs", path: "shared::types", source: SHARED }, "app.shared")],
    )
    .unwrap()
}

#[test]
fn only_this_crates_types_get_kotlin_swift_and_a_codec() {
    let types = types();
    let kotlin = types.kotlin("app").unwrap();
    assert!(kotlin.contains("import app.shared.Anchor\nimport app.shared.Placement\n"), "{kotlin}");
    assert!(kotlin.contains("sealed interface Change {"), "{kotlin}");
    assert!(kotlin.contains("  value class Moved(val value: Placement) : Change\n"), "{kotlin}");
    assert!(!kotlin.contains("class Placement") && !kotlin.contains("interface Anchor"), "{kotlin}");
    // In the owner's own package, nothing to import.
    assert!(!types.kotlin("app.shared").unwrap().contains("import app.shared."));

    let swift = types.swift().unwrap();
    assert!(swift.contains("public enum Change {"), "{swift}");
    assert!(!swift.contains("struct Placement") && !swift.contains("enum Anchor"), "{swift}");

    let rust = types.rust_impls("crate");
    assert!(rust.contains("use crate::changes::*;\nuse shared::types::*;\n"), "{rust}");
    assert!(rust.contains("impl rex::Encode for Change {"), "{rust}");
    assert!(!rust.contains("for Placement") && !rust.contains("for Anchor"), "{rust}");
    assert_eq!(types.path_of("Placement"), Some("shared::types"));
}

#[test]
fn a_name_declared_here_and_in_a_used_file_is_an_error() {
    let error = match RustTypes::parse_files_using(
        &[TypesFile { name: "changes.rs", path: "crate::changes", source: "pub struct Anchor { pub x: i32 }" }],
        &[(TypesFile { name: "shared/types.rs", path: "shared::types", source: SHARED }, "app.shared")],
    ) {
        Ok(_) => panic!("two Anchors parsed"),
        Err(error) => error,
    };
    assert!(
        error.starts_with("Anchor is declared in changes.rs (crate::changes) and in shared/types.rs (shared::types)"),
        "{error}"
    );
}

#[test]
fn a_type_neither_file_declares_is_an_error() {
    let error = match RustTypes::parse_files_using(
        &[TypesFile { name: "changes.rs", path: "crate::changes", source: "pub struct A { pub at: Spot }" }],
        &[(TypesFile { name: "shared/types.rs", path: "shared::types", source: SHARED }, "app.shared")],
    ) {
        Ok(_) => panic!("parsed"),
        Err(error) => error,
    };
    assert_eq!(error, "A uses Spot, which none of the files declares");
}
