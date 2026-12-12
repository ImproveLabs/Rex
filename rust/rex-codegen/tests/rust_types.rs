//! Types that Rust declares become Swift: records, enums, unions and the types nested in them, from one Rust file
//! (`rex-apple-fixture/src/inventory_types.rs`, which `rex-apple-fixture` round-trips through Swift).
use rex_codegen::RustTypes;

const INVENTORY: &str = include_str!("../../rex-apple-fixture/src/inventory_types.rs");
const INVENTORY_SCAN: &str = include_str!("fixtures/apple/inventory.scan-exports.json");

#[test]
fn a_file_of_rust_declarations_becomes_swift() {
    let types = RustTypes::parse(INVENTORY).unwrap();
    assert_eq!(types.names(), ["Item", "Location", "Condition", "Change", "Moved", "Stock"]);
    let swift = types.swift().unwrap();
    for expected in [
        "@RexRecord\nnonisolated public struct Item {\n  public var id: Int = 0\n  public var name: String = \"\"\n  public var quantity: UInt32 = 0\n  public var condition: Condition = .new\n  public var tags: [String] = []\n  public var location: Location? = nil\n  public var photo: Data = Data()\n}",
        "nonisolated public enum Condition: String, Sendable, RexEnum {\n  case new\n  case used\n  case needsRepair\n}",
        "@RexUnion\nnonisolated public enum Change {\n  case added(Item)\n  case removed(id: Int)\n  case moved(id: Int, to: Location)\n  case cleared\n}",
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
        "A.n: `usize` has no Swift form: use a fixed-width integer or a String"
    );
    assert_eq!(
        error("pub struct A<T> { pub n: T }"),
        "A is generic: a shared type is the same in every build, so it can't be"
    );
    assert!(error("pub enum E { Pair(i32, i32) }").starts_with("E::Pair carries several unnamed values"));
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
        generated.contains("use crate::inventory_types::{Item, Location, Condition, Change, Stock};"),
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
