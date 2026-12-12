//! rex-codegen generate [--manifest-path <Cargo.toml>] [--package <name>]
//! rex-codegen check [--manifest-path <Cargo.toml>] [--package <name>]
//! rex-codegen explain <REXnnnn>
//! rex-codegen [--apple <manifest.json>] [--android <manifest.json>] [--module <JsName>]... --out <file.rs> [--check]
//!             [--rust-types <types.rs>[=<crate::types>]]... [--rust-path <crate::types>]
//! rex-codegen swift-record <Name> <field:RustType>...
//! rex-codegen swift-types <types.rs>[=<crate::types>]... --swift <out.swift> --rust <out.rs> [--path <crate::types>]
//!             [--uses <types.rs>=<other::types>]... [--check]
//! rex-codegen kotlin-types <types.rs>[=<crate::types>]... --kotlin <out.kt> --package <package> --rust <out.rs> [--path <crate::types>]
//!             [--uses <types.rs>=<other::types>@<kotlin.package>]... [--check]
//!
//! `generate` writes the crate's `generated/` folder from its declarations (REX.md section 7); `check` writes nothing
//! and fails naming the files that differ and the declarations that changed them. `--package` picks a member of the
//! workspace `--manifest-path` names. `explain` prints what an error code means and how to fix it.
//!
//! Writes the typed Rust API of the modules in the manifests to `--out`: give the Apple manifest (`rex-apple-scan`),
//! the Android one (Android's compiler plugin), or both for one API over both platforms. With `--check`, writes
//! nothing and fails when the file differs from what the manifests produce. `swift-record` prints the Swift
//! `@RexRecord` of a record that Rust declares. `swift-types` reads files of Rust declarations (records, enums,
//! unions) and writes their Swift and their Rust codec impls, one file of each for them all; give the same files to
//! the module generation as `--rust-types`, and the bindings use those types as declared. Each file names the module
//! path that reaches its types (`types.rs=crate::types`); a single file may take it from `--path` (`--rust-path`)
//! instead. A type may use one another file declares; two of one name are an error naming both files. `kotlin-types`
//! does the same for Kotlin, in the module's package. `--uses` names a file of types another crate owns (its Rust
//! path, and for Kotlin the package that crate writes them in): these types may use its types, which get no Swift,
//! Kotlin or codec here; give it to the module generation as another `--rust-types`.
fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    if let Some(command @ ("generate" | "check")) = arguments.first().map(String::as_str) {
        let usage = "usage: rex-codegen generate|check [--manifest-path <Cargo.toml>] [--package <name>]";
        let (mut manifest, mut package) = (std::path::PathBuf::from("Cargo.toml"), None);
        let mut rest = arguments.iter().skip(1);
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--manifest-path" => manifest = rest.next().unwrap_or_else(|| fail(2, usage)).into(),
                "--package" | "-p" => package = Some(rest.next().unwrap_or_else(|| fail(2, usage))),
                _ => fail(2, usage),
            }
        }
        if let Some(package) = package {
            manifest = rex_codegen::project::manifest_of(&manifest, package).unwrap_or_else(|error| fail(1, &error));
        }
        match rex_codegen::project::generate(&manifest, command == "check") {
            Ok(changed) => {
                for path in changed {
                    println!("wrote {path}");
                }
                return;
            }
            Err(error) => fail(1, &error),
        }
    }
    if arguments.first().map(String::as_str) == Some("explain") {
        let [_, code] = arguments.as_slice() else { fail(2, "usage: rex-codegen explain <REXnnnn>") };
        match rex_decl::codes::describe(&code.to_uppercase()) {
            Some(description) => println!("{}: {description}", code.to_uppercase()),
            None => fail(1, &format!("{code} is not a Rex error code: they run REX0100 to REX0403")),
        }
        return;
    }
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
        let usage = "usage: rex-codegen swift-types <types.rs>[=<crate::types>]... --swift <out.swift> --rust <out.rs> [--path <crate::types>] [--uses <types.rs>=<other::types>]... [--check]";
        let mut rest = arguments.iter().skip(1);
        let (mut sources, mut swift, mut rust, mut path, mut check) = (Vec::new(), None, None, None, false);
        let mut uses = Vec::new();
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--swift" => swift = rest.next().cloned(),
                "--uses" => uses.push(rest.next().cloned().unwrap_or_else(|| fail(2, usage))),
                "--rust" => rust = rest.next().cloned(),
                "--path" => path = rest.next().cloned(),
                "--check" => check = true,
                source if !source.starts_with("--") => sources.push(source.to_string()),
                _ => fail(2, usage),
            }
        }
        let (Some(swift), Some(rust)) = (swift, rust) else { fail(2, usage) };
        let result = match single(&sources, path.as_deref()) {
            _ if !uses.is_empty() => {
                let used = used_types(&uses, false, usage);
                rex_codegen::sync_rust_types_using(
                    &sources_with_paths(&sources, path.as_deref(), usage),
                    &used.iter().map(UsedFile::as_used).collect::<Vec<_>>(),
                    std::path::Path::new(&swift),
                    std::path::Path::new(&rust),
                    check,
                )
            }
            Some((source, path)) => rex_codegen::sync_rust_types(
                std::path::Path::new(source),
                std::path::Path::new(&swift),
                std::path::Path::new(&rust),
                path,
                check,
            ),
            None => rex_codegen::sync_rust_types_files(
                &sources_with_paths(&sources, path.as_deref(), usage),
                std::path::Path::new(&swift),
                std::path::Path::new(&rust),
                check,
            ),
        };
        if let Err(error) = result {
            fail(1, &error);
        }
        return;
    }
    if arguments.first().map(String::as_str) == Some("kotlin-types") {
        let usage = "usage: rex-codegen kotlin-types <types.rs>[=<crate::types>]... --kotlin <out.kt> --package <package> --rust <out.rs> [--path <crate::types>] [--uses <types.rs>=<other::types>@<kotlin.package>]... [--check]";
        let mut rest = arguments.iter().skip(1);
        let mut uses = Vec::new();
        let mut sources = Vec::new();
        let (mut kotlin, mut package, mut rust, mut path, mut check) = (None, None, None, None, false);
        while let Some(argument) = rest.next() {
            match argument.as_str() {
                "--kotlin" => kotlin = rest.next().cloned(),
                "--uses" => uses.push(rest.next().cloned().unwrap_or_else(|| fail(2, usage))),
                "--package" => package = rest.next().cloned(),
                "--rust" => rust = rest.next().cloned(),
                "--path" => path = rest.next().cloned(),
                "--check" => check = true,
                source if !source.starts_with("--") => sources.push(source.to_string()),
                _ => fail(2, usage),
            }
        }
        let (Some(kotlin), Some(package), Some(rust)) = (kotlin, package, rust) else { fail(2, usage) };
        let result = match single(&sources, path.as_deref()) {
            _ if !uses.is_empty() => {
                let used = used_types(&uses, true, usage);
                rex_codegen::sync_kotlin_types_using(
                    &sources_with_paths(&sources, path.as_deref(), usage),
                    &used.iter().map(UsedFile::as_used).collect::<Vec<_>>(),
                    std::path::Path::new(&kotlin),
                    &package,
                    std::path::Path::new(&rust),
                    check,
                )
            }
            Some((source, path)) => rex_codegen::sync_kotlin_types(
                std::path::Path::new(source),
                std::path::Path::new(&kotlin),
                &package,
                std::path::Path::new(&rust),
                path,
                check,
            ),
            None => rex_codegen::sync_kotlin_types_files(
                &sources_with_paths(&sources, path.as_deref(), usage),
                std::path::Path::new(&kotlin),
                &package,
                std::path::Path::new(&rust),
                check,
            ),
        };
        if let Err(error) = result {
            fail(1, &error);
        }
        return;
    }
    let mut manifests = Vec::new();
    let mut rust_types = Vec::new();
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
            "--rust-types" => rust_types.push(rest.next().unwrap_or_else(|| fail(2, "--rust-types needs a file")).clone()),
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
    let declared = match single(&rust_types, rust_path.as_deref()) {
        _ if rust_types.is_empty() && rust_path.is_some() => fail(2, "give --rust-types and --rust-path together"),
        _ if rust_types.is_empty() => None,
        Some((file, path)) => {
            let text = std::fs::read_to_string(file).unwrap_or_else(|e| fail(1, &format!("{file}: {e}")));
            let types = rex_codegen::RustTypes::parse(&text).unwrap_or_else(|e| fail(1, &format!("{file}: {e}")));
            Some((types, path.to_string()))
        }
        None => {
            let sources = sources_with_paths(&rust_types, rust_path.as_deref(), "give each --rust-types file its path: --rust-types <types.rs>=<crate::types>, or one --rust-path for a single file");
            Some((rex_codegen::read_rust_types(&sources).unwrap_or_else(|e| fail(1, &e)), String::new()))
        }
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

/// The one types file given the old way (`<types.rs>` with `--path`), which generation reads as it always has.
fn single<'a>(sources: &'a [String], path: Option<&'a str>) -> Option<(&'a str, &'a str)> {
    match (sources, path) {
        ([source], Some(path)) if !source.contains('=') => Some((source, path)),
        _ => None,
    }
}

/// Each types file with the module path that reaches its types: its own (`<types.rs>=<crate::types>`), or `path`.
fn sources_with_paths<'a>(
    sources: &'a [String],
    path: Option<&'a str>,
    usage: &str,
) -> Vec<(&'a std::path::Path, &'a str)> {
    if sources.is_empty() {
        fail(2, usage);
    }
    sources
        .iter()
        .map(|source| match source.rsplit_once('=') {
            Some((file, path)) => (std::path::Path::new(file), path),
            None => (std::path::Path::new(source.as_str()), path.unwrap_or_else(|| fail(2, usage))),
        })
        .collect()
}

fn fail(code: i32, message: &str) -> ! {
    // An error with a code is already in rustc's form.
    match message.contains("error[REX") {
        true => eprintln!("{message}"),
        false => eprintln!("rex-codegen: {message}"),
    }
    std::process::exit(code)
}

/// A file of types another crate owns (`--uses`).
struct UsedFile {
    source: std::path::PathBuf,
    path: String,
    kotlin_package: String,
}

impl UsedFile {
    fn as_used(&self) -> rex_codegen::UsedTypes<'_> {
        rex_codegen::UsedTypes { source: &self.source, path: &self.path, kotlin_package: &self.kotlin_package }
    }
}

/// `--uses <types.rs>=<other::types>`, with `@<kotlin.package>` for Kotlin.
fn used_types(uses: &[String], kotlin: bool, usage: &str) -> Vec<UsedFile> {
    uses.iter()
        .map(|used| {
            let (source, rest) = used.split_once('=').unwrap_or_else(|| fail(2, usage));
            let (path, package) = match rest.split_once('@') {
                Some((path, package)) => (path, package),
                None if !kotlin => (rest, ""),
                None => fail(2, usage),
            };
            UsedFile { source: source.into(), path: path.into(), kotlin_package: package.into() }
        })
        .collect()
}
