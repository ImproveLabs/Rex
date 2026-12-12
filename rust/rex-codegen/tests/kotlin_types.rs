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
    assert!(error("pub enum E { Placed { screen: Option<i32> } }")
        .starts_with("E::Placed: a union case's single value can't be optional"));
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
