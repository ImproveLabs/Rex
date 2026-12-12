//! Types that Rust declares become Swift: records, enums, unions and the types nested in them, from one Rust file
//! (`rex-apple-fixture/src/inventory_types.rs`, which `rex-apple-fixture` round-trips through Swift).
use rex_codegen::RustTypes;

const INVENTORY: &str = include_str!("../../rex-apple-fixture/src/inventory_types.rs");
const INVENTORY_SCAN: &str = include_str!("fixtures/apple/inventory.scan-exports.json");

#[test]
fn a_file_of_rust_declarations_becomes_swift() {
    let types = RustTypes::parse(INVENTORY).unwrap();
    assert_eq!(
        types.names(),
        ["Item", "Location", "Condition", "Change", "Moved", "Rated", "Review", "Rejected", "Stock"]
    );
    let swift = types.swift().unwrap();
    for expected in [
        "@RexRecord\nnonisolated public struct Item {\n  public var id: Int = 0\n  public var name: String = \"\"\n  public var quantity: UInt32 = 0\n  public var condition: Condition = .new\n  public var tags: [String] = []\n  public var location: Location? = nil\n  public var photo: Data = Data()\n}",
        "nonisolated public enum Condition: String, Sendable, RexEnum {\n  case new\n  case used\n  case needsRepair\n}",
        "@RexUnion\nnonisolated public enum Change {\n  case added(Item)\n  case removed(id: Int)\n  case moved(id: Int, to: Location)\n  /// A union inside a union.\n  case reviewed(Review)\n  /// A union inside the record of a case.\n  case rated(id: Int, review: Review)\n  case cleared\n}",
        "  public var byAisle: [String: [Int]] = [:]\n  public var lastChange: Change? = nil\n  public var weightKg: Double = 0\n",
    ] {
        assert!(swift.contains(expected), "{expected}\n---\n{swift}");
    }
    let rust = types.rust_impls("crate::inventory_types");
    assert!(rust.contains("use crate::inventory_types::*;"), "{rust}");
    assert!(rust.contains("Condition::NeedsRepair => \"needsRepair\","), "{rust}");
    assert!(rust.contains("Change::Moved { id, to } => {\n                out.put_i32(2);"), "{rust}");
}

#[test]
fn what_has_no_swift_form_is_an_error_naming_it() {
    let error = |source: &str| RustTypes::parse(source).err().unwrap_or_else(|| panic!("no error for {source}"));
    assert_eq!(
        error("pub struct A { pub n: usize }"),
        "1:23: A.n: `usize` has no Swift form: use a fixed-width integer or a String"
    );
    assert_eq!(
        error("pub struct A<T> { pub n: T }"),
        "1:13: A is generic: a shared type is the same in every build, so it can't be"
    );
    assert!(error("pub enum E { Pair(i32, i32) }").starts_with("1:18: E::Pair carries several unnamed values"));
    assert_eq!(error("pub struct A { pub b: B }"), "A uses B, which this file doesn't declare");
    assert_eq!(error("pub enum E { Default, Other }"), "E::Default is `default` in Swift, a keyword: rename it");
    assert_eq!(
        error("pub enum E { Moved { a: i32, b: i32 } }\npub struct Moved { pub x: i32 }"),
        "two declarations name Moved (a union case with two or more values is a record of the case's name)"
    );
    assert!(error("pub struct A { pub m: HashMap<i32, i32> }").contains("a dictionary's keys are strings"));
}

#[test]
fn the_bindings_use_the_rust_types_and_check_them_against_the_swift() {
    let types = RustTypes::parse(INVENTORY).unwrap();
    let declared = rex_codegen::Declared { path: "crate::inventory_types", types: &types };
    let generated = rex_codegen::generate_with(&[INVENTORY_SCAN], None, Some(&declared)).unwrap();
    assert!(
        generated.contains("use crate::inventory_types::{Item, Location, Condition, Change, Review, Stock};"),
        "{generated}"
    );
    for declaration in
        ["pub struct Item", "pub enum Condition", "pub enum Change", "pub struct Moved", "pub struct Stock"]
    {
        assert!(!generated.contains(declaration), "{declaration} is declared again\n{generated}");
    }
    assert!(generated.contains("pub fn apply(&self, change: &Change) -> rex::Result<Stock>"), "{generated}");

    // A Swift declaration that no longer matches the Rust one fails generation, naming both.
    let edited = INVENTORY.replace("pub shelf: i32,", "pub shelf: i64,");
    let types = RustTypes::parse(&edited).unwrap();
    let declared = rex_codegen::Declared { path: "crate::inventory_types", types: &types };
    let error = rex_codegen::generate_with(&[INVENTORY_SCAN], None, Some(&declared)).unwrap_err();
    assert!(
        error.contains(": the Swift declaration differs from the Rust one in crate::inventory_types: Swift "),
        "{error}"
    );
    assert!(
        error.contains("Location{aisle:string,shelf:i32}") && error.contains("Location{aisle:string,shelf:i64}"),
        "{error}"
    );
}

/// The inventory types in two files: `Item`, `Location` and `Condition` in one, and `Change` and `Stock`, which use
/// them, in the other.
fn two_files() -> (String, String) {
    let split = INVENTORY.find("/// A union of every kind of variant").unwrap();
    (INVENTORY[..split].to_string(), format!("use std::collections::HashMap;\n{}", &INVENTORY[split..]))
}

#[test]
fn several_files_of_rust_declarations_are_one_set() {
    let (items, changes) = two_files();
    let file = |name, path, source| rex_codegen::TypesFile { name, path, source };
    let types = RustTypes::parse_files(&[
        file("items.rs", "crate::items", &items),
        file("changes.rs", "crate::changes", &changes),
    ])
    .unwrap();
    // The same types as one file, and the same Swift: a type may use one another file declares.
    assert_eq!(types.names(), RustTypes::parse(INVENTORY).unwrap().names());
    assert_eq!(types.swift().unwrap(), RustTypes::parse(INVENTORY).unwrap().swift().unwrap());
    assert_eq!(types.path_of("Stock"), Some("crate::changes"));
    let rust = types.rust_impls("crate");
    assert!(rust.contains("use crate::items::*;\nuse crate::changes::*;\n"), "{rust}");
    assert!(!rust.contains("use crate::*;"), "{rust}");

    // The bindings import each type from its own file's module.
    let declared = rex_codegen::Declared { path: "", types: &types };
    let generated = rex_codegen::generate_with(&[INVENTORY_SCAN], None, Some(&declared)).unwrap();
    assert!(
        generated.contains(
            "#[allow(unused_imports)]\nuse crate::items::{Item, Location, Condition};\n#[allow(unused_imports)]\nuse crate::changes::{Change, Review, Stock};"
        ),
        "{generated}"
    );
    let edited = changes.replace("pub weight_kg: f64,", "pub weight_kg: f32,");
    let types = RustTypes::parse_files(&[
        file("items.rs", "crate::items", &items),
        file("changes.rs", "crate::changes", &edited),
    ])
    .unwrap();
    let declared = rex_codegen::Declared { path: "", types: &types };
    let error = rex_codegen::generate_with(&[INVENTORY_SCAN], None, Some(&declared)).unwrap_err();
    assert!(error.contains("the Swift declaration differs from the Rust one in crate::changes"), "{error}");

    // One file alone writes what `parse` writes.
    let one = RustTypes::parse_files(&[file("inventory.rs", "crate::inventory_types", INVENTORY)]).unwrap();
    assert_eq!(one.rust_impls("ignored"), RustTypes::parse(INVENTORY).unwrap().rust_impls("crate::inventory_types"));
}

#[test]
fn a_name_two_files_declare_is_an_error_naming_both() {
    let (items, _) = two_files();
    let file = |name, path, source| rex_codegen::TypesFile { name, path, source };
    let error = |files: &[rex_codegen::TypesFile<'_>]| RustTypes::parse_files(files).err().expect("an error");
    assert_eq!(
        error(&[
            file("items.rs", "crate::items", &items),
            file("more.rs", "crate::more", "pub struct Location { pub aisle: String }"),
        ]),
        "Location is declared in items.rs (crate::items) and in more.rs (crate::more): Swift, Kotlin and the bindings need one type per name, so rename one (a union case with two or more values is a record of the case's name)"
    );
    // A union case's record counts as a name.
    assert!(error(&[
        file("a.rs", "crate::a", "pub enum E { Moved { a: i32, b: i32 } }"),
        file("b.rs", "crate::b", "pub struct Moved { pub x: i32 }"),
    ])
    .starts_with("Moved is declared in a.rs (crate::a) and in b.rs (crate::b)"));
    // A type no file declares.
    assert_eq!(
        error(&[file("a.rs", "crate::a", "pub struct A { pub b: B }"), file("c.rs", "crate::c", "pub struct C {}")]),
        "A uses B, which none of the files declares"
    );
    assert_eq!(error(&[file("a.rs", "crate::a", "pub struct A {")]).split(':').next(), Some("a.rs"));
}

#[test]
fn rust_doc_comments_become_swift_doc_comments() {
    let source = r#"
/// Where a window is.
///
/// Rust and Swift both read it.
pub struct Spot {
    /// Metres from the floor.
    pub height: f64,
    pub label: String,
}

/// How fast.
pub enum Speed {
    /// Faster.
    Fast,
    Slow,
}

/// What changed.
pub enum Change {
    /// Opened, with its id.
    Opened {
        /// The window's id.
        id: i32,
        title: String,
    },
    /// Moved.
    Moved(
        /// Where to.
        Spot,
    ),
    Gone,
}
"#;
    let swift = RustTypes::parse(source).unwrap().swift().unwrap();
    for expected in [
        "/// Where a window is.\n///\n/// Rust and Swift both read it.\n@RexRecord\nnonisolated public struct Spot {\n  /// Metres from the floor.\n  public var height: Double = 0\n  public var label: String = \"\"\n}\n",
        "/// How fast.\nnonisolated public enum Speed: String, Sendable, RexEnum {\n  /// Faster.\n  case fast\n  case slow\n}\n",
        "/// What changed.\n@RexUnion\nnonisolated public enum Change {\n  /// Opened, with its id.\n  ///\n  /// - id: The window's id.\n  case opened(id: Int32, title: String)\n  /// Moved.\n  ///\n  /// - value: Where to.\n  case moved(Spot)\n  case gone\n}\n",
    ] {
        assert!(swift.contains(expected), "missing:\n{expected}\n---\n{swift}");
    }
}
