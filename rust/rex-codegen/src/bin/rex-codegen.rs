//! rex-codegen [--apple <manifest.json>] [--android <manifest.json>] [--module <JsName>]... --out <file.rs> [--check]
//! rex-codegen swift-record <Name> <field:RustType>...
//!
//! Writes the typed Rust API of the modules in the manifests to `--out`: give the Apple manifest (`rex-apple-scan`),
//! the Android one (Android's compiler plugin), or both for one API over both platforms. With `--check`, writes
//! nothing and fails when the file differs from what the manifests produce. `swift-record` prints the Swift
//! `@RexRecord` of a record that Rust declares.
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
    let mut manifests = Vec::new();
    let mut out = None;
    let mut check = false;
    let mut modules: Vec<String> = Vec::new();
    let mut rest = arguments.iter();
    while let Some(argument) = rest.next() {
        match argument.as_str() {
            "--apple" | "--android" => manifests.push(rest.next().unwrap_or_else(|| fail(2, &format!("{argument} needs a file"))).clone()),
            "--out" => out = Some(rest.next().unwrap_or_else(|| fail(2, "--out needs a file")).clone()),
            "--check" => check = true,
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
    let generated =
        rex_codegen::generate_modules(&texts, (!only.is_empty()).then_some(&only[..])).unwrap_or_else(|e| fail(1, &e));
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
