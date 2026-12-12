//! A Swift `@RexUnion` and a Kotlin `@Union` that declare the same union generate one Rust enum: Swift's case `at`
//! and Kotlin's class `At` are one member, and a case with two labeled values carries the same record as a Kotlin
//! `data class` variant. A union the two declare differently fails generation, naming both.

const APPLE: &str = include_str!("fixtures/apple/targets.scan-exports.json");
const ANDROID: &str = include_str!("fixtures/android/rex-test.scan-exports.json");

#[test]
fn a_swift_union_and_a_kotlin_union_generate_one_rust_enum() {
    let generated = rex_codegen::generate(&[APPLE, ANDROID]).unwrap();
    let declaration =
        "#[derive(Debug, Clone, PartialEq)]\npub enum Target {\n    Index(i32),\n    At(At),\n    None,\n}";
    assert_eq!(generated.matches(declaration).count(), 1, "{generated}");
    // Not gated to one platform: both have it.
    assert!(!generated.contains("rex::on_apple! {\n    /// Union `Target`"), "{generated}");
    assert_eq!(generated.matches("pub struct At {\n    pub x: f64,\n    pub y: f64,\n}").count(), 1, "{generated}");
}

#[test]
fn a_union_declared_differently_fails_naming_both() {
    let apple = APPLE.replacen(
        "\"name\": \"Int32\"\n            }\n          },\n          {\n            \"name\": \"at\"",
        "\"name\": \"Int\"\n            }\n          },\n          {\n            \"name\": \"at\"",
        1,
    );
    assert_ne!(apple, APPLE, "the fixture's index case changed");
    let error = rex_codegen::generate(&[&apple, ANDROID]).unwrap_err();
    assert!(error.contains("union Target differs between the platforms"), "{error}");
    assert!(error.contains("Swift Target(Index:i64|At:At{x:f64,y:f64}|None:tag)"), "{error}");
    assert!(error.contains("Kotlin Target(Index:i32|At:At{x:f64,y:f64}|None:tag)"), "{error}");
}

#[test]
fn an_apple_union_alone_generates_its_codec() {
    let generated = rex_codegen::generate(&[APPLE]).unwrap();
    // Only Apple declares it, so it sits in `rex::on_apple!`, one level in.
    assert!(generated.contains("rex::on_apple! {\n    /// Union `Target`"), "{generated}");
    assert!(generated.contains("Target::At(value) => {\n                    out.put_i32(1);"), "{generated}");
    assert!(generated.contains("2 => Ok(Target::None),"), "{generated}");
    assert!(generated.contains("pub fn pick(&self, index: i32) -> rex::Result<Target> {"), "{generated}");
}

#[test]
fn a_union_that_holds_itself_is_named_inside_itself() {
    use rex_codegen::model::{Manifest, Platform, Ty, Union};
    // JSON's shapes: a list of values and a map of them, each the union again.
    let json = Union {
        name: "Json".into(),
        members: vec![
            ("null".into(), None),
            ("number".into(), Some(Ty::F64)),
            ("items".into(), Some(Ty::List(Box::new(Ty::Union("Json".into()))))),
            ("fields".into(), Some(Ty::Map(Box::new(Ty::Union("Json".into()))))),
        ],
    };
    let manifest =
        Manifest { platform: Platform::Android, modules: vec![], records: vec![], enums: vec![], unions: vec![json] };
    assert_eq!(
        rex_codegen::canonical(&Ty::Union("Json".into()), &manifest),
        "Json(Null:tag|Number:f64|Items:[Json]|Fields:{string:Json})"
    );
}
