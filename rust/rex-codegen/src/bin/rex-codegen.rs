//! rex-codegen [--apple <manifest.json>] [--android <manifest.json>] [--module <JsName>]... --out <file.rs> [--check]
//! rex-codegen swift-record <Name> <field:RustType>...
//! rex-codegen swift-types <types.rs> --swift <out.swift> --rust <out.rs> --path <crate::types> [--check]
//! rex-codegen kotlin-types <types.rs> --kotlin <out.kt> --package <package> --rust <out.rs> --path <crate::types> [--check]
//!
//! Writes the typed Rust API of the modules in the manifests to `--out`: give the Apple manifest (`rex-apple-scan`),
//! the Android one (Android's compiler plugin), or both for one API over both platforms. With `--check`, writes
//! nothing and fails when the file differs from what the manifests produce. `swift-record` prints the Swift
//! `@RexRecord` of a record that Rust declares. `swift-types` reads a file of Rust declarations (records, enums,
//! unions) and writes their Swift and their Rust codec impls; give the same file to the module generation as
//! `--rust-types <types.rs> --rust-path <crate::types>`, and the bindings use those types as declared. `kotlin-types`
//! does the same for Kotlin, in the module's package.
fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    if arguments.first().map(String::as_str) == Some("swift-record") {
        let [_, name, fields @ ..] = arguments.as_slice() else {
            fail(2, "usage: rex-codegen swift-record <Name> <field:RustType>...");
        };
        let fields: Vec<rex_codegen::RustField<'_>> = fields
            .iter()
            .map(|field| {
                let (name, rust_type) =
                    field.split_once(':').unwrap_or_else(|| fail(2, &format!("'{field}' is not field:RustType")));
                rex_codegen::RustField { name, rust_type }
            })
            .collect();
        match rex_codegen::swift_record(name, &fields) {
            Ok(swift) => print!("{swift}"),
            Err(error) => fail(1, &error),
        }
        return;
    }
    if arguments.first().map(String::as_str) == Some("swift-types") {
        let usage = "usage: rex-codegen swift-types <types.rs> --swift <out.swift> --rust <out.rs> --path <crate::types> [--check]";
        let mut rest = arguments.iter().skip(1);
        let source = rest.next().unwrap_or_else(|| fail(2, usage)).clone();
        let (mut swift, mut rust, mut path, mut check) = (None, None, None, false);
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--swift" => swift = rest.next().cloned(),
                "--rust" => rust = rest.next().cloned(),
                "--path" => path = rest.next().cloned(),
                "--check" => check = true,
                _ => fail(2, usage),
            }
        }
        let (Some(swift), Some(rust), Some(path)) = (swift, rust, path) else { fail(2, usage) };
        if let Err(error) = rex_codegen::sync_rust_types(
            std::path::Path::new(&source),
            std::path::Path::new(&swift),
            std::path::Path::new(&rust),
            &path,
            check,
        ) {
            fail(1, &error);
        }
        return;
    }
    if arguments.first().map(String::as_str) == Some("kotlin-types") {
        let usage = "usage: rex-codegen kotlin-types <types.rs> --kotlin <out.kt> --package <package> --rust <out.rs> --path <crate::types> [--check]";
        let mut rest = arguments.iter().skip(1);
        let source = rest.next().unwrap_or_else(|| fail(2, usage)).clone();
        let (mut kotlin, mut package, mut rust, mut path, mut check) = (None, None, None, None, false);
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--kotlin" => kotlin = rest.next().cloned(),
                "--package" => package = rest.next().cloned(),
                "--rust" => rust = rest.next().cloned(),
                "--path" => path = rest.next().cloned(),
                "--check" => check = true,
                _ => fail(2, usage),
            }
        }
        let (Some(kotlin), Some(package), Some(rust), Some(path)) = (kotlin, package, rust, path) else {
            fail(2, usage)
        };
        if let Err(error) = rex_codegen::sync_kotlin_types(
            std::path::Path::new(&source),
            std::path::Path::new(&kotlin),
            &package,
            std::path::Path::new(&rust),
            &path,
            check,
        ) {
            fail(1, &error);
        }
        return;
    }
    let mut manifests = Vec::new();
    let mut rust_types = None;
    let mut rust_path = None;
    let mut out = None;
    let mut check = false;
    let mut modules: Vec<String> = Vec::new();
    let mut rest = arguments.iter();
    while let Some(argument) = rest.next() {
        match argument.as_str() {
            "--apple" | "--android" => manifests.push(rest.next().unwrap_or_else(|| fail(2, &format!("{argument} needs a file"))).clone()),
            "--out" => out = Some(rest.next().unwrap_or_else(|| fail(2, "--out needs a file")).clone()),
            "--check" => check = true,
            "--rust-types" => rust_types = Some(rest.next().unwrap_or_else(|| fail(2, "--rust-types needs a file")).clone()),
            "--rust-path" => rust_path = Some(rest.next().unwrap_or_else(|| fail(2, "--rust-path needs a path")).clone()),
            "--module" => modules.push(rest.next().unwrap_or_else(|| fail(2, "--module needs a name")).clone()),
            other => fail(2, &format!("unknown argument '{other}'\nusage: rex-codegen [--apple <manifest>] [--android <manifest>] --out <file.rs> [--check]")),
        }
    }
    let Some(out) = out else {
        fail(2, "usage: rex-codegen [--apple <manifest>] [--android <manifest>] --out <file.rs> [--check]")
    };
    if manifests.is_empty() {
        fail(2, "give at least one manifest (--apple or --android)");
    }
    let texts: Vec<String> = manifests
        .iter()
        .map(|path| std::fs::read_to_string(path).unwrap_or_else(|e| fail(1, &format!("{path}: {e}"))))
        .collect();
    let texts: Vec<&str> = texts.iter().map(String::as_str).collect();
    let only: Vec<&str> = modules.iter().map(String::as_str).collect();
    let declared = match (rust_types, rust_path) {
        (Some(file), Some(path)) => {
            let text = std::fs::read_to_string(&file).unwrap_or_else(|e| fail(1, &format!("{file}: {e}")));
            Some((rex_codegen::RustTypes::parse(&text).unwrap_or_else(|e| fail(1, &format!("{file}: {e}"))), path))
        }
        (None, None) => None,
        _ => fail(2, "give --rust-types and --rust-path together"),
    };
    let declared = declared.as_ref().map(|(types, path)| rex_codegen::Declared { path, types });
    let generated = rex_codegen::generate_with(&texts, (!only.is_empty()).then_some(&only[..]), declared.as_ref())
        .unwrap_or_else(|e| fail(1, &e));
    match rex_codegen::write_generated(generated, std::path::Path::new(&out), check) {
        Ok(true) => println!("wrote {out}"),
        Ok(false) => println!("{out} is up to date"),
        Err(error) => fail(1, &error),
    }
}

fn fail(code: i32, message: &str) -> ! {
    eprintln!("rex-codegen: {message}");
    std::process::exit(code)
}
