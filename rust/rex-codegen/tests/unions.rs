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

#[test]
fn a_union_inside_a_union_or_a_record_is_written_out_in_the_canonical_form_and_the_codec() {
    use rex_codegen::model::{Field, Manifest, Platform, Record, Ty, Union};
    let consent =
        Union { name: "Consent".into(), members: vec![("granted".into(), None), ("later".into(), Some(Ty::I32))] };
    let change = Union {
        name: "Change".into(),
        members: vec![
            ("answered".into(), Some(Ty::Union("Consent".into()))),
            ("asked".into(), Some(Ty::Record("Prompt".into()))),
            ("closed".into(), None),
        ],
    };
    let prompt = Record {
        name: "Prompt".into(),
        file: None,
        fields: vec![
            Field { name: "consent".into(), ty: Ty::Union("Consent".into()), optional_on_wire: false },
            Field {
                name: "previous".into(),
                ty: Ty::Optional(Box::new(Ty::Union("Consent".into()))),
                optional_on_wire: false,
            },
        ],
    };
    let manifest = Manifest {
        platform: Platform::Android,
        modules: vec![],
        records: vec![prompt],
        enums: vec![],
        unions: vec![consent, change],
    };
    // The inner union is written out in full wherever it appears, so a change to it is a change to each type
    // holding it.
    assert_eq!(
        rex_codegen::canonical(&Ty::Union("Change".into()), &manifest),
        "Change(Answered:Consent(Granted:tag|Later:i32)|Asked:Prompt{consent:Consent(Granted:tag|Later:i32),previous:Consent(Granted:tag|Later:i32)?}|Closed:tag)"
    );
}
