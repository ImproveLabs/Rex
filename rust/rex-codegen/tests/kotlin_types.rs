//! Types that Rust declares become Kotlin: `@Record` classes, `Enumerable` enums and `@Union` sealed interfaces, from
//! one Rust file. The declarations below are the Rust form of `rex-test`'s Kotlin types (`RexTestModule.kt`), so the
//! manifest Android's compiler plugin wrote for those (`fixtures/android/rex-test.scan-exports.json`) is what the
//! generated Kotlin must produce.
use rex_codegen::RustTypes;

const REX_TEST_SCAN: &str = include_str!("fixtures/android/rex-test.scan-exports.json");

const DECLARED: &str = r#"
use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Mode {
    Fast,
    Slow,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Target {
    Index(i32),
    At { x: f64, y: f64 },
    None,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Tick {
    pub count: i32,
    pub label: String,
    pub at: Option<Point>,
}
"#;

#[test]
fn a_file_of_rust_declarations_becomes_kotlin() {
    let types = RustTypes::parse(DECLARED).unwrap();
    let kotlin = types.kotlin("rex.test").unwrap();
    for expected in [
        "package rex.test\n\nimport io.github.expo.modules.v2.Enumerable\nimport io.github.expo.modules.v2.Record\nimport io.github.expo.modules.v2.Tag\nimport io.github.expo.modules.v2.Union\n",
        "@Record\ndata class Point(\n  val x: Double,\n  val y: Double,\n)\n",
        "enum class Mode(val value: String) : Enumerable {\n  FAST(\"fast\"),\n  SLOW(\"slow\"),\n}\n",
        "@Union\nsealed interface Target {\n  @JvmInline\n  value class Index(val value: Int) : Target\n\n  @Record\n  data class At(\n    val x: Double,\n    val y: Double,\n  ) : Target\n\n  @Tag(\"none\")\n  data object None : Target\n}\n",
        "@Record\ndata class Tick(\n  val count: Int,\n  val label: String,\n  val at: Point?,\n)\n",
    ] {
        assert!(kotlin.contains(expected), "{expected}\n---\n{kotlin}");
    }

    let many = RustTypes::parse(
        "pub struct A { pub on_wire: Vec<u8>, pub names: Vec<String>, pub counts: HashMap<String, i64>, pub small: i16 }\npub enum E { OpenConnection }",
    )
    .unwrap()
    .kotlin("p")
    .unwrap();
    assert!(
        many.contains("  val onWire: ByteArray,\n  val names: List<String>,\n  val counts: Map<String, Long>,\n  val small: Short,\n"),
        "{many}"
    );
    assert!(many.contains("  OPEN_CONNECTION(\"openConnection\"),"), "{many}");
}

#[test]
fn what_has_no_kotlin_form_is_an_error_naming_it() {
    let error = |source: &str| {
        RustTypes::parse(source).unwrap().kotlin("p").err().unwrap_or_else(|| panic!("no error for {source}"))
    };
    assert_eq!(
        error("pub struct A { pub n: u32 }"),
        "A.n: `u32` has no Kotlin form (Kotlin's integers that cross are signed): use i32 or i64"
    );
    assert_eq!(
        error("pub struct A { pub at: rex::Date }"),
        "A.at: rex::Url and rex::Date have no Kotlin form: use a String or an i64"
    );
    assert_eq!(error("pub struct A { pub object: bool }"), "A.object is `object` in Kotlin, a keyword: rename it");
}

#[test]
fn the_bindings_use_the_rust_types_and_check_them_against_the_kotlin() {
    let types = RustTypes::parse(DECLARED).unwrap();
    let declared = rex_codegen::Declared { path: "crate::types", types: &types };
    let generated = rex_codegen::generate_with(&[REX_TEST_SCAN], None, Some(&declared)).unwrap();
    assert!(generated.contains("use crate::types::{Point, Mode, Target, Tick};"), "{generated}");
    for declaration in ["pub struct Point", "pub enum Mode", "pub enum Target", "pub struct At", "pub struct Tick"] {
        assert!(!generated.contains(declaration), "{declaration} is declared again\n{generated}");
    }

    // Kotlin that no longer matches the Rust declaration fails generation, naming both.
    let edited = DECLARED.replace("pub label: String,", "pub label: Option<String>,");
    let types = RustTypes::parse(&edited).unwrap();
    let declared = rex_codegen::Declared { path: "crate::types", types: &types };
    let error = rex_codegen::generate_with(&[REX_TEST_SCAN], None, Some(&declared)).unwrap_err();
    assert!(
        error.starts_with("Tick: the Kotlin declaration differs from the Rust one in crate::types: Kotlin "),
        "{error}"
    );
    assert!(error.contains("label:string,") && error.contains("label:string?,"), "{error}");
}

#[test]
fn a_union_javascript_cant_tell_apart_becomes_a_rex_union() {
    let kotlin = |source: &str| RustTypes::parse(source).unwrap().kotlin("p").unwrap();
    // Each of these, as an `@Union`, the compiler plugin rejects: a case an earlier one takes every value of, or a
    // single optional value.
    for (source, reason) in [
        (
            "pub enum E { Placed { screen: Option<i32> }, Gone }",
            "Placed's single value is optional, and JavaScript's null would pick no case",
        ),
        (
            "pub enum E { Opened { id: i32, title: String }, Launched { id: i32, title: String } }",
            "Opened takes every value Launched would",
        ),
        ("pub enum E { Count(i32), Total(i32) }", "Count takes every value Total would"),
        ("pub enum E { Ratio(f64), Count(i32) }", "Ratio takes every value Count would"),
        ("pub enum E { Name(String), Gone }", "Name takes every value Gone would"),
        // Two cases holding the same record, or with the same one named field.
        (
            "pub struct Id { pub value: i32 }\npub enum E { Suspended(Id), Forget(Id) }",
            "Suspended takes every value Forget would",
        ),
        ("pub enum E { Suspended { id: String }, Forget { id: String } }", "Suspended takes every value Forget would"),
        // A case holding another union.
        (
            "pub enum C { Granted, Later(i32) }\npub enum E { Answered(C), Gone }",
            "Answered holds the union C, and JavaScript can't pick a case inside a case",
        ),
        (
            "pub enum E { Loose { a: Option<i32>, b: Option<i32> }, Tight { c: i32, d: i32 } }",
            "Loose takes every value Tight would",
        ),
        (
            "pub struct P { pub x: f64 }\npub enum E { At(P), Moved { x: f64, by: f64 } }",
            "At takes every value Moved would",
        ),
    ] {
        let generated = kotlin(source);
        assert!(
            generated.contains(&format!("// JavaScript can't pass it: {reason}. Not an error: Kotlin and Rust pass a @RexUnion; mark the members that use it @RustOnly, or give the cases values JavaScript tells apart to make it an @Union.\n@RexUnion\nsealed interface E {{")),
            "{generated}"
        );
        assert!(generated.contains("import dev.improve.rex.RexUnion\n"), "{generated}");
        // The union a case holds may itself be one JavaScript passes.
        assert_eq!(
            generated.contains("import io.github.expo.modules.v2.Union\n"),
            source.contains("pub enum C"),
            "{generated}"
        );
    }
    let placed = kotlin("pub enum E { Placed { screen: Option<i32> }, Gone }");
    assert!(placed.contains("  @JvmInline\n  value class Placed(val screen: Int?) : E\n"), "{placed}");

    // These JavaScript tells apart: they stay `@Union`s.
    for source in [
        "pub enum E { Count(i32), Ratio(f64) }",
        "pub enum E { Index(i32), At { x: f64, y: f64 }, None }",
        "pub enum E { Small { a: i32, b: i32 }, Large { c: i32, d: i32 } }",
        "pub enum E { Gone, Tick(bool), Name(String), Bytes(Vec<u8>), Items(Vec<i32>) }",
    ] {
        let generated = kotlin(source);
        assert!(generated.contains("@Union\nsealed interface E {"), "{source}\n{generated}");
        assert!(!generated.contains("RexUnion"), "{source}\n{generated}");
    }
}

#[test]
fn rust_doc_comments_become_kdoc() {
    let source = r#"
/// Where a window is.
///
/// Rust and Kotlin both read it.
pub struct Spot {
    /// Metres from the floor, never */ the end.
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
    /// Gone.
    Gone,
}
"#;
    let kotlin = RustTypes::parse(source).unwrap().kotlin("p").unwrap();
    for expected in [
        "/**\n * Where a window is.\n *\n * Rust and Kotlin both read it.\n */\n@Record\ndata class Spot(\n  /** Metres from the floor, never *&#47; the end. */\n  val height: Double,\n  val label: String,\n)\n",
        "/** How fast. */\nenum class Speed(val value: String) : Enumerable {\n  /** Faster. */\n  FAST(\"fast\"),\n  SLOW(\"slow\"),\n}\n",
        "/** What changed. */\n@Union\nsealed interface Change {\n  /** Opened, with its id. */\n  @Record\n  data class Opened(\n    /** The window's id. */\n    val id: Int,\n    val title: String,\n  ) : Change\n",
        "  /**\n   * Moved.\n   *\n   * @property value Where to.\n   */\n  @JvmInline\n  value class Moved(val value: Spot) : Change\n",
        "  /** Gone. */\n  @Tag(\"gone\")\n  data object Gone : Change\n",
    ] {
        assert!(kotlin.contains(expected), "missing:\n{expected}\n---\n{kotlin}");
    }
    // A union that is a `@RexUnion` keeps its reason above the documentation.
    let rex = RustTypes::parse("/// Counts.\npub enum E { Count(i32), Total(i32) }").unwrap().kotlin("p").unwrap();
    assert!(
        rex.contains("// JavaScript can't pass it: Count takes every value Total would. Not an error: Kotlin and Rust pass a @RexUnion; mark the members that use it @RustOnly, or give the cases values JavaScript tells apart to make it an @Union.\n/** Counts. */\n@RexUnion\n"),
        "{rex}"
    );
}

#[test]
fn several_files_become_one_kotlin_file_with_their_docs_and_union_kinds() {
    let file = |name, path, source| rex_codegen::TypesFile { name, path, source };
    let types = RustTypes::parse_files(&[
        file("place.rs", "crate::place", "/// A point.\npub struct P {\n    /// Across.\n    pub x: f64,\n}"),
        file(
            "moves.rs",
            "crate::moves",
            "/// How it moved.\npub enum E {\n    /// Placed.\n    At(P),\n    Moved { x: f64, by: f64 },\n}",
        ),
    ])
    .unwrap();
    let kotlin = types.kotlin("p").unwrap();
    for expected in [
        "/** A point. */\n@Record\ndata class P(\n  /** Across. */\n  val x: Double,\n)\n",
        // A union that uses another file's type is judged on it: `At(P)` takes every value `Moved` would.
        "// JavaScript can't pass it: At takes every value Moved would. Not an error: Kotlin and Rust pass a @RexUnion; mark the members that use it @RustOnly, or give the cases values JavaScript tells apart to make it an @Union.\n/** How it moved. */\n@RexUnion\nsealed interface E {\n",
        "  /** Placed. */\n  @JvmInline\n  value class At(val value: P) : E\n",
    ] {
        assert!(kotlin.contains(expected), "missing:\n{expected}\n---\n{kotlin}");
    }
}
