use std::path::PathBuf;

use rex_codegen::project;

fn fixture(name: &str, source: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("rex-constants-{name}-{}", std::process::id()));
    std::fs::create_dir_all(dir.join("src")).unwrap();
    std::fs::write(
        dir.join("Cargo.toml"),
        "[package]\nname = \"sample-crate\"\nversion = \"0.1.0\"\nedition = \"2021\"\n[workspace]\n",
    )
    .unwrap();
    std::fs::write(dir.join("src/lib.rs"), source).unwrap();
    dir.join("Cargo.toml")
}

#[test]
fn renders_literals_arithmetic_arrays_and_records_in_the_selected_languages() {
    let manifest = fixture(
        "outputs",
        r#"
        const BASE: u32 = 3;
        mod values {
            pub const STEP: u32 = 2;
        }
        use crate::values::STEP as SHIFT;
        /// The longest name, in characters.
        #[rex::constant(typescript, kotlin, swift)]
        pub const NAME_LENGTH: u32 = (BASE << SHIFT) * 4 + (7 % 3) - (2 / 2);
        #[rex::constant(typescript, kotlin, swift)]
        pub const LICENSES: &[&str] = &["MIT", "Apache-2.0"];
        #[rex::constant(typescript, kotlin, swift)]
        pub const BYTES: [u8; 2] = [1, 255];
        #[rex::constant(typescript, kotlin, swift)]
        pub const EMPTY: [u8; 0] = [];
        #[rex::constant(typescript, kotlin, swift)]
        pub const ON: bool = true;
        #[rex::constant(typescript, kotlin, swift)]
        pub const NOTE: &str = "hello\n$world\0";
        #[rex::constant(typescript, kotlin, swift)]
        pub const TENTH: f32 = 1.0 / 10.0;
        #[rex::constant(typescript, kotlin, swift)]
        pub const RATIO: f64 = (3 as f64) / -2.0;
        #[rex::constant(kotlin, swift)]
        pub const LARGE: u64 = 9007199254740993;
        #[rex::constant(typescript, kotlin, swift)]
        pub const MIN: i8 = -128;
        #[rex::constant(typescript)]
        pub const WRAPPED: u8 = 256u16 as u8;
        #[derive(rex::Record)]
        pub struct Limits { pub max_width: u32, pub enabled: bool }
        #[rex::constant(typescript, kotlin, swift)]
        pub const LIMITS: Limits = Limits { enabled: ON, max_width: NAME_LENGTH };
        #[rex::module(swift = "Measurements")]
        pub trait Measurements { fn width(&self) -> u32; }
    "#,
    );
    let files = project::files(&project::read(&manifest).unwrap()).unwrap();
    let ts = &files["typescript/constants.gen.ts"];
    for expected in [
        "The longest name, in characters.",
        "export const NAME_LENGTH = 48;",
        "export const LICENSES = [\"MIT\", \"Apache-2.0\"] as const;",
        "export const ON = true;",
        "export const TENTH = 0.10000000149011612;",
        "export const RATIO = -1.5;",
        "export const LIMITS = { \"maxWidth\": 48, \"enabled\": true } as const;",
        "export const WRAPPED = 0;",
    ] {
        assert!(ts.contains(expected), "missing {expected}: {ts}");
    }
    assert!(!ts.contains("import ") && !ts.contains("export const BASE") && !ts.contains("export const LARGE"));
    let kt = &files["kotlin/sample_crate/SampleCrateConstants.kt"];
    assert!(kt.contains("const val NAME_LENGTH: UInt = 48u") && kt.contains("val LICENSES = listOf<String>"));
    assert!(kt.contains("const val NOTE = \"hello\\n\\$world\\u0000\""));
    assert!(kt.contains("const val TENTH: Float = 0.1f") && kt.contains("listOf<UByte>(1u, 255u)"));
    assert!(kt.contains("val EMPTY = emptyList<UByte>()") && !kt.contains("WRAPPED"));
    assert!(kt.contains("const val LARGE: ULong = 9007199254740993uL"));
    let swift = &files["swift/SampleCrateConstants.swift"];
    assert!(
        swift.contains("public enum SampleCrateConstants")
            && swift.contains("public static let NAME_LENGTH = UInt32(48)")
    );
    assert!(swift.contains("public static let NOTE = \"hello\\n$world\\u{0}\""));
    assert!(swift.contains("public static let EMPTY = [] as [UInt8]") && !swift.contains("WRAPPED"));

    project::generate(&manifest, false).unwrap();
    project::generate(&manifest, true).unwrap();
    let file = manifest.with_file_name("src/lib.rs");
    let changed = std::fs::read_to_string(&file).unwrap().replace("const BASE: u32 = 3", "const BASE: u32 = 4");
    std::fs::write(file, changed).unwrap();
    let error = project::generate(&manifest, true).unwrap_err();
    assert!(error.contains("REX0402") && error.contains("NAME_LENGTH"), "{error}");
    let changed = project::files(&project::read(&manifest).unwrap()).unwrap();
    assert_eq!(files["rex.json"], changed["rex.json"]);
    std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
}

#[test]
fn reports_attribute_expression_overflow_and_representation_errors() {
    for (name, source, code) in [
        ("empty", "#[rex::constant] pub const BAD: u32 = 1;", "REX0112"),
        ("unknown", "#[rex::constant(java)] pub const BAD: u32 = 1;", "REX0112"),
        ("repeat", "#[rex::constant(swift, swift)] pub const BAD: u32 = 1;", "REX0112"),
        ("invalid-name", r#"#[rex::constant(typescript, name = "first-name")] pub const BAD: u32 = 1;"#, "REX0112"),
        ("reserved-name", r#"#[rex::constant(typescript, name = "class")] pub const BAD: u32 = 1;"#, "REX0112"),
        ("native-name", r#"#[rex::constant(swift, name = "FIRST")] pub const BAD: u32 = 1;"#, "REX0112"),
        (
            "duplicate-name",
            r#"#[rex::constant(typescript, name = "FIRST", name = "SECOND")] pub const BAD: u32 = 1;"#,
            "REX0112",
        ),
        ("private", "#[rex::constant(swift)] const BAD: u32 = 1;", "REX0112"),
        ("call", "#[rex::constant(typescript)] pub const BAD: u32 = compute();", "REX0216"),
        ("unknown-ref", "#[rex::constant(typescript)] pub const BAD: u32 = other::VALUE;", "REX0216"),
        ("cycle", "const OTHER: u32 = BAD; #[rex::constant(typescript)] pub const BAD: u32 = OTHER;", "REX0216"),
        (
            "non-record",
            "struct Other { x: u32 } #[rex::constant(typescript)] pub const BAD: Other = Other { x: 1 };",
            "REX0216",
        ),
        ("overflow", "#[rex::constant(typescript)] pub const BAD: u8 = 255 + 1 - 1;", "REX0217"),
        ("div-zero", "#[rex::constant(typescript)] pub const BAD: u32 = 1 / 0;", "REX0217"),
        ("shift", "#[rex::constant(typescript)] pub const BAD: u8 = 1 << 8;", "REX0217"),
        ("kotlin-wide", "#[rex::constant(typescript, kotlin)] pub const BAD: u128 = 1 << 100;", "REX0218"),
    ] {
        let manifest = fixture(name, source);
        let error = project::generate(&manifest, false).unwrap_err();
        assert!(
            error.contains(code) && error.contains("BAD") && error.contains("src/lib.rs") && error.contains("help:"),
            "{error}"
        );
        assert!(!manifest.parent().unwrap().join("generated").exists());
        std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
    }
}

#[test]
fn constants_only_write_the_languages_they_list() {
    let manifest = fixture("one-language", "#[rex::constant(typescript)] pub const FLAG: bool = false;");
    let project = project::read(&manifest).unwrap();
    let files = project::files(&project).unwrap();
    assert!(files.contains_key("typescript/constants.gen.ts"));
    assert!(!files.keys().any(|name| name.starts_with("swift/") || name.starts_with("kotlin/")));
    std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
}

#[test]
fn typescript_values_keep_safe_numbers_readonly_tuples_and_nullable_types() {
    let manifest = fixture(
        "typescript-values",
        r#"
        #[rex::constant(typescript)]
        pub const COUNT: usize = 2usize;
        #[rex::constant(typescript)]
        pub const OFFSET: isize = -2isize;
        #[rex::constant(typescript)]
        pub const UPPER: u64 = 9007199254740991;
        #[rex::constant(typescript)]
        pub const LOWER: i64 = -9007199254740991;

        #[rex::constant(typescript)]
        pub const PACKS: &[(&str, usize)] = &[("one", COUNT), ("two", COUNT + 1)];
        #[rex::constant(typescript)]
        pub const NESTED: [((bool,), &[(&str, isize)]); 1] = [((true,), &[("value", OFFSET)])];
        #[rex::constant(typescript)]
        pub const PRESENT: Option<u64> = Some(UPPER);
        #[rex::constant(typescript)]
        pub const ABSENT: std::option::Option<&str> = Option::None;
        #[rex::constant(typescript)]
        pub const MIXED: (&str, Option<usize>) = ("value", None);
        #[rex::constant(typescript)]
        pub const EMPTY: &[Option<u32>] = &[];
        #[derive(rex::Record)]
        pub struct Entry { pub class_id: Option<u32>, pub id: u32 }
        #[rex::constant(typescript)]
        pub const RECORD: Option<Entry> = Some(Entry { class_id: None, id: 9 });
        #[rex::constant(typescript)]
        pub const OPTIONAL_TUPLE: Option<(&str, usize)> = Some(("one", COUNT));

        mod first {
            #[rex::constant(typescript, kotlin)]
            pub const MANIFEST: u32 = 1;
        }
        mod second {
            #[rex::constant(typescript, name = "PACK_MANIFEST")]
            pub const MANIFEST: u32 = 2;
            #[rex::constant(typescript)]
            pub const COPY: u32 = MANIFEST;
        }
    "#,
    );
    project::generate(&manifest, false).unwrap();
    let dir = manifest.parent().unwrap();
    let ts = std::fs::read_to_string(dir.join("generated/typescript/constants.gen.ts")).unwrap();
    for expected in [
        "export const COUNT = 2;",
        "export const OFFSET = -2;",
        "export const UPPER = 9007199254740991;",
        "export const LOWER = -9007199254740991;",
        r#"export const PACKS = [["one", 2], ["two", 3]] as const;"#,
        r#"export const NESTED = [[[true], [["value", -2]]]] as const;"#,
        "export const PRESENT: number | null = 9007199254740991 as const;",
        "export const ABSENT: string | null = null;",
        r#"export const MIXED: readonly [string, number | null] = ["value", null] as const;"#,
        "export const EMPTY: ReadonlyArray<number | null> = [] as const;",
        r#"export const RECORD: { readonly "classId": number | null; readonly "id": number } | null = { "classId": null, "id": 9 } as const;"#,
        r#"export const OPTIONAL_TUPLE: readonly [string, number] | null = ["one", 2] as const;"#,
        "export const MANIFEST = 1;",
        "export const PACK_MANIFEST = 2;",
        "export const COPY = 2;",
    ] {
        assert!(ts.contains(expected), "missing {expected}: {ts}");
    }
    let kotlin =
        std::fs::read_to_string(dir.join("generated/android/kotlin/sample_crate/SampleCrateConstants.kt")).unwrap();
    assert!(kotlin.contains("const val MANIFEST: UInt = 1u") && !kotlin.contains("PACK_MANIFEST"));

    std::fs::write(
        dir.join("usage.ts"),
        r#"
        import { ABSENT, EMPTY, MIXED, PACKS, PRESENT } from "./generated/typescript/constants.gen";
        type Equal<A, B> = [A, B] extends [B, A] ? true : false;
        const types: [
            Equal<typeof PRESENT, number | null>,
            Equal<typeof ABSENT, string | null>,
            Equal<typeof MIXED, readonly [string, number | null]>,
            Equal<typeof EMPTY, ReadonlyArray<number | null>>
        ] = [true, true, true, true];
        const [name, count]: readonly [string, number] = PACKS[0];
        // @ts-expect-error A tuple field is readonly.
        PACKS[0][1] = count;
        void [types, name];
        "#,
    )
    .unwrap();
    let output = std::process::Command::new(std::env::var_os("TSC").unwrap_or_else(|| "tsc".into()))
        .current_dir(dir)
        .args(["--strict", "--noEmit", "--target", "ES2022", "usage.ts"])
        .output()
        .expect("run tsc (set TSC to its path)");
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stdout));
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn typescript_rejects_unsafe_integers_and_reports_both_paths_for_collisions() {
    let outside = [
        ("signed-below", "pub const OUTSIDE: i64 = -9007199254740992;"),
        ("unsigned-above", "pub const OUTSIDE: u64 = 9007199254740992;"),
        ("primitive-limit", "pub const OUTSIDE: u64 = u64::MAX;"),
        ("nested", "pub const OUTSIDE: &[(&str, Option<i64>)] = &[(\"wide\", Some(i64::MAX))];"),
    ];
    let pointer_limits = [
        ("usize-above", "pub const OUTSIDE: usize = usize::MAX;"),
        ("isize-below", "pub const OUTSIDE: isize = isize::MIN;"),
    ];
    let pointer_limits = if usize::BITS == 64 { &pointer_limits[..] } else { &[] };
    for &(fixture_name, value) in outside.iter().chain(pointer_limits) {
        let manifest = fixture(fixture_name, &format!("#[rex::constant(typescript)] {value}"));
        let error = project::generate(&manifest, false).unwrap_err();
        assert!(
            error.contains("REX0218") && error.contains("OUTSIDE") && error.contains("Number.MAX_SAFE_INTEGER"),
            "{error}"
        );
        assert!(!manifest.parent().unwrap().join("generated").exists());
        std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
    }
    for (fixture_name, second) in [
        ("collision", "#[rex::constant(typescript)] pub const MANIFEST: u32 = 2;"),
        ("renamed-collision", "#[rex::constant(typescript, name = \"MANIFEST\")] pub const COPY: u32 = 2;"),
    ] {
        let source = format!(
            "mod first {{ #[rex::constant(typescript)] pub const MANIFEST: u32 = 1; }} mod second {{ {second} }}"
        );
        let manifest = fixture(fixture_name, &source);
        let error = project::generate(&manifest, false).unwrap_err();
        let second_path = if fixture_name == "collision" { "second::MANIFEST" } else { "second::COPY" };
        assert!(
            error.contains("REX0404") && error.contains("first::MANIFEST") && error.contains(second_path),
            "{error}"
        );
        std::fs::remove_dir_all(manifest.parent().unwrap()).unwrap();
    }
}
