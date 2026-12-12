//! Writes the typed Rust API of Rex modules from their manifests (`model.rs`): one struct per module with one method
//! per `@Rex` member, and one Rust type per record, enum and union. Give it the Apple manifest (`rex-apple-scan`), the
//! Android manifest (Android's compiler plugin), or both: a module on both platforms becomes one struct whose
//! methods call Swift on Apple targets and Kotlin elsewhere, so the same call site compiles for both. A member that
//! only one platform has is generated inside that platform's `rex::on_apple!`/`rex::on_android!` block, and a member
//! that the two platforms declare differently fails generation, naming both (see [`canonical`]).
//!
//! The API, on both platforms:
//!
//! - The struct is named by the module's JavaScript name; `Module::get()` binds it once (`try_get()` returns the
//!   error), checking it against what the code was generated from. Android also has `bind(&Host)` and `bind_as`.
//! - Methods are the snake case of the JavaScript name. Every call returns `rex::Result<T>`; an async member
//!   returns a `rex::AsyncCall<T>` future that has already started (dropping it cancels the call).
//! - A property is a getter `x()` and, where the module has a setter, `set_x(value)`.
//! - An event is `on_<name>(|payload: rex::Result<P>| ..) -> rex::Result<rex::Subscription>`.
//! - Scalars and enums go by value; strings as `&str`, lists as `&[T]`, everything else by reference.
//! - Closure parameters are `&rex::Closure<(A, B), R>` or `&rex::AsyncClosure<(A, B), R>`.

pub mod convert;
pub mod model;
pub mod project;
pub mod spec;

mod rust_types;
mod typescript;
pub use rust_types::{RustType, RustTypes, TypesFile};

use model::{Binding, Enum, Event, Field, Function, Manifest, Module, Platform, Property, Record, Ty, Union};
use std::collections::{BTreeMap, HashMap};
use std::fmt::Write as _;

/// A whole-crate error in rustc's form, as a declaration's error is printed (REX.md section 8):
/// `` error[CODE]: `place`: message ``, then `   = help: ...`.
pub(crate) fn coded(code: &str, place: &str, message: impl std::fmt::Display, help: impl std::fmt::Display) -> String {
    format!("error[{code}]: `{place}`: {message}\n   = help: {help}")
}

/// The Rust API of every module in the manifests (one JSON document per platform).
pub fn generate(manifests: &[&str]) -> Result<String, String> {
    generate_modules(manifests, None)
}

/// The Rust API of the named modules (by JavaScript name) and the types they use: for a crate that calls a few modules
/// of a larger manifest, such as one shared by both platforms.
pub fn generate_modules(manifests: &[&str], only: Option<&[&str]>) -> Result<String, String> {
    generate_with(manifests, only, None)
}

/// Records, enums and unions that Rust declares ([`RustTypes`], reachable at `path`, such as `crate::types`, or each at
/// its own file's path when read with [`RustTypes::parse_files`]): the bindings use them as declared instead of
/// declaring their own, after checking that the manifest's Swift types match them field for field.
pub struct Declared<'a> {
    pub path: &'a str,
    pub types: &'a RustTypes,
}

/// [`generate_modules`], with types that Rust declares.
pub fn generate_with(
    manifests: &[&str],
    only: Option<&[&str]>,
    declared: Option<&Declared<'_>>,
) -> Result<String, String> {
    let mut manifests = manifests.iter().map(|json| model::read(json)).collect::<Result<Vec<_>, _>>()?;
    if let Some(only) = only {
        for manifest in &mut manifests {
            restrict(manifest, only);
        }
        for name in only {
            if !manifests.iter().any(|m| m.modules.iter().any(|module| module.js_name == *name)) {
                return Err(format!("no module '{name}' in the manifests"));
            }
        }
    }
    let mut seen = Vec::new();
    for manifest in &manifests {
        if seen.contains(&manifest.platform) {
            return Err(format!("two {} manifests: merge them into one", manifest.platform));
        }
        seen.push(manifest.platform);
    }
    let mut generator = Generator::new(&manifests)?;
    generator.declared = declared;
    generator.generate()
}

/// The Rust items of modules already read into the model (a module declared in Rust, [`declaration`]): no file
/// header, no `MODULES` and `bind_all`, for the macro to expand to.
pub fn generate_items(manifests: &[Manifest], declared: Option<&Declared<'_>>) -> Result<String, String> {
    let mut generator = Generator::new(manifests)?;
    generator.declared = declared;
    generator.fragment = true;
    generator.generate()
}

/// Writes `path` when it differs from what the manifests generate, or with `check`, fails instead. Returns whether
/// the file changed.
pub fn sync(manifests: &[&str], path: &std::path::Path, check: bool) -> Result<bool, String> {
    write_generated(generate(manifests)?, path, check)
}

/// [`sync`], with types that Rust declares.
pub fn sync_with(
    manifests: &[&str],
    path: &std::path::Path,
    check: bool,
    declared: &Declared<'_>,
) -> Result<bool, String> {
    write_generated(generate_with(manifests, None, Some(declared))?, path, check)
}

/// Reads the Rust declarations of shared types in `source` and writes their Swift (`swift`) and their Rust codec impls
/// (`rust`, a module of the declaring crate that reaches the types at `path`), each only when it differs, or with
/// `check`, fails instead. Returns the declarations, for [`sync_with`].
pub fn sync_rust_types(
    source: &std::path::Path,
    swift: &std::path::Path,
    rust: &std::path::Path,
    path: &str,
    check: bool,
) -> Result<RustTypes, String> {
    let text = std::fs::read_to_string(source).map_err(|e| format!("{}: {e}", source.display()))?;
    let types = RustTypes::parse(&text).map_err(|e| format!("{}: {e}", source.display()))?;
    write_generated(types.swift()?, swift, check)?;
    write_generated(types.rust_impls(path), rust, check)?;
    Ok(types)
}

/// [`sync_rust_types`] for Kotlin: writes the Kotlin of the declarations in `source` (`kotlin`, a file in `package`)
/// and their Rust codec impls (`rust`), each only when it differs, or with `check`, fails instead. Returns the
/// declarations, for [`sync_with`].
pub fn sync_kotlin_types(
    source: &std::path::Path,
    kotlin: &std::path::Path,
    package: &str,
    rust: &std::path::Path,
    path: &str,
    check: bool,
) -> Result<RustTypes, String> {
    let text = std::fs::read_to_string(source).map_err(|e| format!("{}: {e}", source.display()))?;
    let types = RustTypes::parse(&text).map_err(|e| format!("{}: {e}", source.display()))?;
    let generated = types.kotlin(package).map_err(|e| format!("{}: {e}", source.display()))?;
    write_generated(generated, kotlin, check)?;
    write_generated(types.rust_impls(path), rust, check)?;
    Ok(types)
}

/// Reads several files of Rust declarations as one set ([`RustTypes::parse_files`]): each file is the module path that
/// reaches its types (`crate::geometry`).
pub fn read_rust_types(sources: &[(&std::path::Path, &str)]) -> Result<RustTypes, String> {
    let texts = sources
        .iter()
        .map(|(source, _)| std::fs::read_to_string(source).map_err(|e| format!("{}: {e}", source.display())))
        .collect::<Result<Vec<_>, _>>()?;
    let names: Vec<String> = sources.iter().map(|(source, _)| source.display().to_string()).collect();
    let files: Vec<TypesFile<'_>> = sources
        .iter()
        .zip(&texts)
        .zip(&names)
        .map(|(((_, path), source), name)| TypesFile { name, path, source })
        .collect();
    RustTypes::parse_files(&files)
}

/// [`sync_rust_types`] for declarations in several files, each with the module path that reaches its types: writes one
/// Swift file and one file of Rust codec impls for them all. A type may use one another file declares; two of one name
/// are an error naming both files. Returns the declarations, for [`sync_with`].
pub fn sync_rust_types_files(
    sources: &[(&std::path::Path, &str)],
    swift: &std::path::Path,
    rust: &std::path::Path,
    check: bool,
) -> Result<RustTypes, String> {
    let types = read_rust_types(sources)?;
    write_generated(types.swift()?, swift, check)?;
    write_generated(types.rust_impls("crate"), rust, check)?;
    Ok(types)
}

/// [`sync_kotlin_types`] for declarations in several files ([`sync_rust_types_files`]).
pub fn sync_kotlin_types_files(
    sources: &[(&std::path::Path, &str)],
    kotlin: &std::path::Path,
    package: &str,
    rust: &std::path::Path,
    check: bool,
) -> Result<RustTypes, String> {
    let types = read_rust_types(sources)?;
    write_generated(types.kotlin(package)?, kotlin, check)?;
    write_generated(types.rust_impls("crate"), rust, check)?;
    Ok(types)
}

/// A file of Rust declarations that another crate owns, and this crate's types and modules use: that crate writes
/// their Swift, Kotlin and codec ([`sync_kotlin_types`], [`sync_rust_types`]) once, and this crate refers to them.
pub struct UsedTypes<'a> {
    /// The owning crate's file of declarations.
    pub source: &'a std::path::Path,
    /// The Rust path that reaches its types from this crate (`shared_types::types`).
    pub path: &'a str,
    /// The Kotlin package the owning crate writes them in; Swift ignores it.
    pub kotlin_package: &'a str,
}

/// Reads this crate's files of declarations (`sources`, each with the module path that reaches its types) and the
/// files of types other crates own that they use ([`RustTypes::parse_files_using`]), as one set for [`sync_with`].
pub fn read_rust_types_using(
    sources: &[(&std::path::Path, &str)],
    used: &[UsedTypes<'_>],
) -> Result<RustTypes, String> {
    let read =
        |source: &std::path::Path| std::fs::read_to_string(source).map_err(|e| format!("{}: {e}", source.display()));
    let own_texts = sources.iter().map(|(source, _)| read(source)).collect::<Result<Vec<_>, _>>()?;
    let used_texts = used.iter().map(|u| read(u.source)).collect::<Result<Vec<_>, _>>()?;
    let own_names: Vec<String> = sources.iter().map(|(source, _)| source.display().to_string()).collect();
    let used_names: Vec<String> = used.iter().map(|u| u.source.display().to_string()).collect();
    let own: Vec<TypesFile<'_>> = sources
        .iter()
        .zip(&own_texts)
        .zip(&own_names)
        .map(|(((_, path), source), name)| TypesFile { name, path, source })
        .collect();
    let used: Vec<(TypesFile<'_>, &str)> = used
        .iter()
        .zip(&used_texts)
        .zip(&used_names)
        .map(|((u, source), name)| (TypesFile { name, path: u.path, source }, u.kotlin_package))
        .collect();
    RustTypes::parse_files_using(&own, &used)
}

/// [`sync_kotlin_types_files`] for declarations that use types other crates own: writes the Kotlin (importing the used
/// types from their package) and codec impls of `sources` only. Returns all the declarations, for [`sync_with`], whose
/// bindings import each used type from its path.
pub fn sync_kotlin_types_using(
    sources: &[(&std::path::Path, &str)],
    used: &[UsedTypes<'_>],
    kotlin: &std::path::Path,
    package: &str,
    rust: &std::path::Path,
    check: bool,
) -> Result<RustTypes, String> {
    let types = read_rust_types_using(sources, used)?;
    write_generated(types.kotlin(package)?, kotlin, check)?;
    write_generated(types.rust_impls("crate"), rust, check)?;
    Ok(types)
}

/// [`sync_rust_types_files`] for declarations that use types other crates own: writes the Swift and codec impls of
/// `sources` only. The used types' Swift must be in the same Swift module, which the owning crate writes it into.
pub fn sync_rust_types_using(
    sources: &[(&std::path::Path, &str)],
    used: &[UsedTypes<'_>],
    swift: &std::path::Path,
    rust: &std::path::Path,
    check: bool,
) -> Result<RustTypes, String> {
    let types = read_rust_types_using(sources, used)?;
    write_generated(types.swift()?, swift, check)?;
    write_generated(types.rust_impls("crate"), rust, check)?;
    Ok(types)
}

/// Writes generated code to `path` when it differs, or with `check`, fails instead. Returns whether the file changed.
pub fn write_generated(generated: String, path: &std::path::Path, check: bool) -> Result<bool, String> {
    let current = std::fs::read_to_string(path).unwrap_or_default();
    if current == generated {
        return Ok(false);
    }
    if check {
        return Err(format!("{} is out of date with the module source: regenerate it (rex-codegen)", path.display()));
    }
    std::fs::write(path, generated).map_err(|e| format!("{}: {e}", path.display()))?;
    Ok(true)
}

/// Where a declaration exists.
#[derive(Clone, Copy, PartialEq)]
enum On {
    Both,
    Only(Platform),
}

impl On {
    fn of(platforms: &[Platform]) -> On {
        if platforms.len() > 1 {
            On::Both
        } else {
            On::Only(platforms[0])
        }
    }
}

struct Generator<'a> {
    manifests: &'a [Manifest],
    records: BTreeMap<String, (&'a Record, Vec<Platform>)>,
    enums: BTreeMap<String, (&'a Enum, Vec<Platform>)>,
    unions: BTreeMap<String, (&'a Union, Vec<Platform>)>,
    /// Each platform's records, for the canonical text.
    by_platform: HashMap<Platform, &'a Manifest>,
    /// Types that Rust declares, which the bindings use instead of declaring.
    declared: Option<&'a Declared<'a>>,
    /// Items only, for a macro to expand to: no file header, no `MODULES` and `bind_all`.
    fragment: bool,
}

impl<'a> Generator<'a> {
    fn new(manifests: &'a [Manifest]) -> Result<Self, String> {
        let mut generator = Generator {
            manifests,
            records: BTreeMap::new(),
            enums: BTreeMap::new(),
            unions: BTreeMap::new(),
            by_platform: manifests.iter().map(|m| (m.platform, m)).collect(),
            declared: None,
            fragment: false,
        };
        // Records, enums and unions with one name on both platforms must cross alike.
        for manifest in manifests {
            for record in &manifest.records {
                generator.records.entry(record.name.clone()).or_insert((record, vec![])).1.push(manifest.platform);
            }
            for enumeration in &manifest.enums {
                generator
                    .enums
                    .entry(enumeration.name.clone())
                    .or_insert((enumeration, vec![]))
                    .1
                    .push(manifest.platform);
            }
            for union in &manifest.unions {
                generator.unions.entry(union.name.clone()).or_insert((union, vec![])).1.push(manifest.platform);
            }
        }
        for (name, (_, platforms)) in generator.records.iter().filter(|(_, (_, p))| p.len() > 1) {
            generator.same(&Ty::Record(name.clone()), platforms, &format!("record {name}"))?;
        }
        for (name, (_, platforms)) in generator.enums.iter().filter(|(_, (_, p))| p.len() > 1) {
            generator.same(&Ty::Enum(name.clone()), platforms, &format!("enum {name}"))?;
        }
        for (name, (_, platforms)) in generator.unions.iter().filter(|(_, (_, p))| p.len() > 1) {
            generator.same(&Ty::Union(name.clone()), platforms, &format!("union {name}"))?;
        }
        Ok(generator)
    }

    /// Fails unless `ty` reads the same on every platform.
    fn same(&self, ty: &Ty, platforms: &[Platform], what: &str) -> Result<(), String> {
        let texts: Vec<(Platform, String)> =
            platforms.iter().map(|p| (*p, canonical(ty, self.by_platform[p]))).collect();
        if texts.iter().all(|(_, t)| *t == texts[0].1) {
            return Ok(());
        }
        Err(format!(
            "{what} differs between the platforms: {}",
            texts.iter().map(|(p, t)| format!("{} {t}", p.language())).collect::<Vec<_>>().join(", ")
        ))
    }

    fn generate(&self) -> Result<String, String> {
        let mut out = String::new();
        if !self.fragment {
            let sources: Vec<String> = self.manifests.iter().map(|m| format!("the {} manifest", m.platform)).collect();
            writeln!(
                out,
                "// @generated by rex-codegen from {}. Do not edit: change the module and generate again.",
                sources.join(" and ")
            )
            .unwrap();
            writeln!(out, "// Include it in a module that allows what generated code does: #[allow(dead_code, unused, non_snake_case, clippy::all)].").unwrap();
            // Its layout is the generator's: `cargo fmt` leaves it alone, so the byte-for-byte check in `sync` holds.
            writeln!(out, "#![cfg_attr(rustfmt, rustfmt::skip)]").unwrap();
        }

        let declared = self.use_declared(&mut out)?;
        for (record, platforms) in self.records.values().filter(|(r, _)| !declared.contains(&r.name)) {
            self.gated(&mut out, On::of(platforms), |out| self.record(out, record, platforms[0]))?;
        }
        for (enumeration, platforms) in self.enums.values().filter(|(e, _)| !declared.contains(&e.name)) {
            self.gated(&mut out, On::of(platforms), |out| self.enumeration(out, enumeration))?;
        }
        for (union, platforms) in self.unions.values().filter(|(u, _)| !declared.contains(&u.name)) {
            self.gated(&mut out, On::of(platforms), |out| self.union(out, union))?;
        }

        // Modules by JavaScript name, with each platform's declaration.
        let mut modules: BTreeMap<&str, Vec<(Platform, &Module)>> = BTreeMap::new();
        for manifest in self.manifests {
            for module in &manifest.modules {
                modules.entry(module.js_name.as_str()).or_default().push((manifest.platform, module));
            }
        }
        for sides in modules.values() {
            self.module(&mut out, sides)?;
        }
        if self.fragment {
            return Ok(out);
        }

        writeln!(out, "\n/// The modules of the manifests, which `bind_all` binds.").unwrap();
        let names: Vec<String> = modules.keys().map(|name| format!("{name:?}")).collect();
        writeln!(out, "pub const MODULES: &[&str] = &[{}];", names.join(", ")).unwrap();
        writeln!(out, "\n/// Binds every module of this platform once (creating its instance), checking each against these bindings.").unwrap();
        writeln!(out, "pub fn bind_all() -> rex::Result<()> {{").unwrap();
        for (name, sides) in &modules {
            let platforms: Vec<Platform> = sides.iter().map(|(p, _)| *p).collect();
            match On::of(&platforms) {
                On::Both => writeln!(out, "    {}::try_get()?;", rust_type_name(name)).unwrap(),
                On::Only(platform) => {
                    writeln!(out, "    {} {{ {}::try_get()?; }}", platform.gate(), rust_type_name(name)).unwrap()
                }
            }
        }
        writeln!(out, "    Ok(())\n}}").unwrap();
        Ok(out)
    }

    /// The types of the manifests that Rust declares: checked against their declarations, then imported. Returns their
    /// names, which generation then skips. A union case's record (`Moved` of `Moved { id, to }`) is skipped but not
    /// imported: in Rust it is the variant's fields.
    fn use_declared(&self, out: &mut String) -> Result<Vec<String>, String> {
        let Some(declared) = self.declared else { return Ok(Vec::new()) };
        let rust = [Platform::Apple, Platform::Android].map(|platform| declared.types.manifest_on(platform));
        let mut names = Vec::new();
        for name in declared.types.names() {
            let platforms: Vec<Platform> = [
                self.records.get(&name).map(|(_, p)| p),
                self.enums.get(&name).map(|(_, p)| p),
                self.unions.get(&name).map(|(_, p)| p),
            ]
            .into_iter()
            .flatten()
            .flatten()
            .copied()
            .collect();
            if platforms.is_empty() {
                continue;
            }
            let ty = declared.types.named(&name);
            for platform in platforms {
                let expected = canonical(&ty, &rust[(platform == Platform::Android) as usize]);
                let actual = canonical(&ty, self.by_platform[&platform]);
                if actual != expected {
                    return Err(format!(
                        "{name}: the {} declaration differs from the Rust one in {}: {} {actual}, Rust {expected}; generate the {} from the Rust declarations again (rex-codegen {})",
                        platform.language(),
                        declared.types.path_of(&name).unwrap_or(declared.path),
                        platform.language(),
                        platform.language(),
                        if platform == Platform::Android { "kotlin-types" } else { "swift-types" }
                    ));
                }
            }
            names.push(name);
        }
        // Imported from the path of each one's file, in the order the files first declare them.
        let mut imported: Vec<(&str, Vec<&str>)> = Vec::new();
        for name in declared.types.types.iter().map(RustType::name).filter(|name| names.iter().any(|n| n == name)) {
            let path = declared.types.path_of(name).unwrap_or(declared.path);
            match imported.iter_mut().find(|(p, _)| *p == path) {
                Some((_, list)) => list.push(name),
                None => imported.push((path, vec![name])),
            }
        }
        for (index, (path, list)) in imported.iter().enumerate() {
            let heading = if index == 0 { "\n// Declared in Rust: the bindings use them as they are.\n" } else { "" };
            writeln!(out, "{heading}#[allow(unused_imports)]\nuse {path}::{{{}}};", list.join(", ")).unwrap();
        }
        Ok(names)
    }

    /// Writes items, inside the platform's gate when only Apple has them. What only Kotlin has stays on every backend:
    /// a Kotlin module is its mock where Kotlin can't run (`rex::kotlin_mock!`), so code that calls it compiles and
    /// tests on any host.
    fn gated(
        &self,
        out: &mut String,
        on: On,
        write: impl FnOnce(&mut String) -> Result<(), String>,
    ) -> Result<(), String> {
        match on {
            On::Both | On::Only(Platform::Android) => write(out),
            On::Only(platform) => {
                let mut inner = String::new();
                write(&mut inner)?;
                writeln!(out, "\n{} {{{}}}", platform.gate(), indent(&inner)).unwrap();
                Ok(())
            }
        }
    }

    // MARK: Types

    fn record(&self, out: &mut String, record: &Record, platform: Platform) -> Result<(), String> {
        let name = rust_type_name(&record.name);
        let types: Vec<String> = record
            .fields
            .iter()
            .map(|f| self.field_type(f))
            .collect::<Result<_, _>>()
            .map_err(|e| format!("{name}: {e}"))?;
        let default = record.fields.iter().all(|f| f.optional_on_wire || self.has_default(&f.ty));
        writeln!(out, "\n/// {} record `{}`.", platform.language(), record.file.as_deref().unwrap_or(&record.name))
            .unwrap();
        writeln!(out, "#[derive(Debug, Clone, PartialEq{})]", if default { ", Default" } else { "" }).unwrap();
        writeln!(out, "pub struct {name} {{").unwrap();
        for (field, ty) in record.fields.iter().zip(&types) {
            writeln!(out, "    pub {}: {ty},", snake(&field.name)).unwrap();
        }
        writeln!(out, "}}\n\nimpl rex::Encode for {name} {{\n    fn encode(&self, out: &mut rex::Writer) {{").unwrap();
        for field in &record.fields {
            writeln!(out, "        rex::Encode::encode(&self.{}, out);", snake(&field.name)).unwrap();
        }
        writeln!(out, "    }}\n}}\n\nimpl rex::Decode for {name} {{\n    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {{\n        Ok({name} {{").unwrap();
        for field in &record.fields {
            writeln!(out, "            {}: rex::Decode::decode(input)?,", snake(&field.name)).unwrap();
        }
        writeln!(out, "        }})\n    }}\n}}").unwrap();
        Ok(())
    }

    fn field_type(&self, field: &Field) -> Result<String, String> {
        let ty = owned(&field.ty)?;
        Ok(if field.optional_on_wire { format!("Option<{ty}>") } else { ty })
    }

    fn has_default(&self, ty: &Ty) -> bool {
        match ty {
            Ty::Record(name) => self
                .records
                .get(name)
                .is_some_and(|(record, _)| record.fields.iter().all(|f| f.optional_on_wire || self.has_default(&f.ty))),
            Ty::Enum(_) | Ty::Union(_) | Ty::Buffer | Ty::SharedRef(_) | Ty::Activity | Ty::Function { .. } => false,
            _ => true,
        }
    }

    fn enumeration(&self, out: &mut String, enumeration: &Enum) -> Result<(), String> {
        let name = rust_type_name(&enumeration.name);
        let (raw_type, read, literal): (&str, &str, fn(&str) -> String) = match &enumeration.raw {
            Ty::String => ("&'static str", "String", |raw| format!("{raw:?}")),
            Ty::I32 => ("i32", "i32", |raw| raw.to_string()),
            Ty::I64 => ("i64", "i64", |raw| raw.to_string()),
            other => return Err(format!("{name}: an enum's raw values cross as String, Int or Long, not {other:?}")),
        };
        writeln!(out, "\n/// Enum `{}`, crossing as its raw value.", enumeration.name).unwrap();
        writeln!(out, "#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]\npub enum {name} {{").unwrap();
        for (case, _) in &enumeration.cases {
            writeln!(out, "    {},", pascal(case)).unwrap();
        }
        writeln!(out, "}}\n\nimpl {name} {{\n    pub fn raw_value(self) -> {raw_type} {{\n        match self {{")
            .unwrap();
        for (case, raw) in &enumeration.cases {
            writeln!(out, "            {name}::{} => {},", pascal(case), literal(raw)).unwrap();
        }
        writeln!(out, "        }}\n    }}\n}}").unwrap();
        writeln!(out, "\nimpl rex::Encode for {name} {{\n    fn encode(&self, out: &mut rex::Writer) {{\n        rex::Encode::encode(&self.raw_value(), out)\n    }}\n}}").unwrap();
        let matched = if read == "String" { "raw.as_str()" } else { "raw" };
        writeln!(out, "\nimpl rex::Decode for {name} {{\n    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {{\n        let raw = <{read} as rex::Decode>::decode(input)?;\n        match {matched} {{").unwrap();
        for (case, raw) in &enumeration.cases {
            writeln!(out, "            {} => Ok({name}::{}),", literal(raw), pascal(case)).unwrap();
        }
        writeln!(out, "            other => Err(rex::Error::new(\"ERR_REX_DECODE\", format!(\"'{{other}}' is not a {name}\"))),\n        }}\n    }}\n}}").unwrap();
        Ok(())
    }

    fn union(&self, out: &mut String, union: &Union) -> Result<(), String> {
        let name = rust_type_name(&union.name);
        writeln!(out, "\n/// Union `{}`: an i32 member index, then that member's value.", union.name).unwrap();
        writeln!(out, "#[derive(Debug, Clone, PartialEq)]\npub enum {name} {{").unwrap();
        for (member, ty) in &union.members {
            match ty {
                Some(ty) => writeln!(out, "    {}({}),", pascal(member), owned(ty)?).unwrap(),
                None => writeln!(out, "    {},", pascal(member)).unwrap(),
            }
        }
        writeln!(out, "}}\n\nimpl rex::Encode for {name} {{\n    fn encode(&self, out: &mut rex::Writer) {{\n        match self {{").unwrap();
        for (index, (member, ty)) in union.members.iter().enumerate() {
            match ty {
                Some(_) => writeln!(out, "            {name}::{}(value) => {{\n                out.put_i32({index});\n                rex::Encode::encode(value, out)\n            }}", pascal(member)).unwrap(),
                None => writeln!(out, "            {name}::{} => out.put_i32({index}),", pascal(member)).unwrap(),
            }
        }
        writeln!(out, "        }}\n    }}\n}}\n\nimpl rex::Decode for {name} {{\n    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {{\n        match input.i32()? {{").unwrap();
        for (index, (member, ty)) in union.members.iter().enumerate() {
            match ty {
                Some(_) => {
                    writeln!(out, "            {index} => Ok({name}::{}(rex::Decode::decode(input)?)),", pascal(member))
                        .unwrap()
                }
                None => writeln!(out, "            {index} => Ok({name}::{}),", pascal(member)).unwrap(),
            }
        }
        writeln!(out, "            other => Err(rex::Error::new(\"ERR_REX_DECODE\", format!(\"{{other}} is not a {name} member\"))),\n        }}\n    }}\n}}").unwrap();
        Ok(())
    }

    // MARK: Modules

    fn module(&self, out: &mut String, sides: &[(Platform, &Module)]) -> Result<(), String> {
        let js_name = &sides[0].1.js_name;
        let name = rust_type_name(js_name);
        let platforms: Vec<Platform> = sides.iter().map(|(p, _)| *p).collect();
        let apple = sides.iter().find(|(p, _)| *p == Platform::Apple).map(|(_, m)| *m);
        let android = sides.iter().find(|(p, _)| *p == Platform::Android).map(|(_, m)| *m);
        let on = On::of(&platforms);

        // The struct, and how each platform binds it.
        let mut declaration = String::new();
        let classes: Vec<String> =
            sides.iter().map(|(p, m)| format!("{} `{}`", p.language(), m.file.as_deref().unwrap_or(&m.name))).collect();
        writeln!(declaration, "\n/// Module `{js_name}`: {}.", classes.join(", ")).unwrap();
        let java_script_only: Vec<&str> =
            sides.iter().flat_map(|(_, m)| m.java_script_only.iter().map(String::as_str)).collect();
        if !java_script_only.is_empty() {
            writeln!(declaration, "/// JavaScript only (`@JS`), so not here: {}.", java_script_only.join(", "))
                .unwrap();
        }
        writeln!(declaration, "pub struct {name} {{\n    inner: {name}Inner,\n}}").unwrap();
        writeln!(declaration, "\nimpl {name} {{\n    pub const NAME: &'static str = {js_name:?};").unwrap();
        writeln!(
            declaration,
            "\n    /// The module, bound on first use (`&'static` on Apple; on Android an `Arc` bound to the current host, bound again\n    /// after a host change). Panics when it is not the module this code was generated from, or (Android) while no\n    /// `RexHost` is started; `try_get` returns the error instead.\n    pub fn get() -> rex::Bound<{name}> {{\n        match Self::try_get() {{\n            Ok(module) => module,\n            Err(error) => panic!(\"{{error}}\"),\n        }}\n    }}\n}}"
        )
        .unwrap();
        if let Some(module) = apple {
            let mut inner = String::new();
            self.apple_binding(&mut inner, &name, module)?;
            if on == On::Both {
                writeln!(declaration, "\nrex::on_apple! {{{}}}", indent(&inner)).unwrap();
            } else {
                declaration.push_str(&inner);
            }
        }
        if let Some(module) = android {
            let mut inner = String::new();
            self.android_binding(&mut inner, &name, module)?;
            if on == On::Both {
                writeln!(declaration, "\nrex::on_android! {{{}}}", indent(&inner)).unwrap();
            } else {
                declaration.push_str(&inner);
            }
        }
        self.gated(out, on, |out| {
            out.push_str(&declaration);
            Ok(())
        })?;

        // Members, by JavaScript name, in the order the first platform declares them.
        let mut functions: Vec<(&str, Vec<(Platform, &Function)>)> = Vec::new();
        let mut properties: Vec<(&str, Vec<(Platform, &Property)>)> = Vec::new();
        let mut events: Vec<(&str, Vec<(Platform, &Event)>)> = Vec::new();
        for (platform, module) in sides {
            for f in &module.functions {
                push(&mut functions, &f.js_name, (*platform, f));
            }
            for p in &module.properties {
                push(&mut properties, &p.js_name, (*platform, p));
            }
            for e in &module.events {
                push(&mut events, &e.js_name, (*platform, e));
            }
        }

        check_rust_names(js_name, &functions, &properties, &events)?;

        let mut shared = String::new();
        let mut only: HashMap<Platform, String> = HashMap::new();
        for (js, members) in &functions {
            let mut text = String::new();
            self.function(&mut text, &name, members).map_err(|e| format!("{js_name}.{js}: {e}"))?;
            place(&mut shared, &mut only, members.iter().map(|(p, _)| *p).collect(), on, text);
        }
        for (js, members) in &properties {
            // The getter where both have one; a setter only where the platform has it.
            let getters: Vec<(Platform, &Property)> = members.clone();
            let mut text = String::new();
            self.getter(&mut text, &getters).map_err(|e| format!("{js_name}.{js}: {e}"))?;
            place(&mut shared, &mut only, getters.iter().map(|(p, _)| *p).collect(), on, text);
            let setters: Vec<(Platform, &Property)> =
                members.iter().filter(|(_, p)| p.setter.is_some()).cloned().collect();
            if !setters.is_empty() {
                let mut text = String::new();
                self.setter(&mut text, &setters).map_err(|e| format!("{js_name}.{js}: {e}"))?;
                place(&mut shared, &mut only, setters.iter().map(|(p, _)| *p).collect(), on, text);
            }
        }
        for (js, members) in &events {
            let mut text = String::new();
            self.event(&mut text, members).map_err(|e| format!("{js_name}.{js}: {e}"))?;
            place(&mut shared, &mut only, members.iter().map(|(p, _)| *p).collect(), on, text);
        }

        // Every event at once: a trait of defaulted methods and one subscription for them all. Only the events of every
        // platform of the module, so the same code subscribes on each.
        let common: Vec<&Event> = events
            .iter()
            .filter(|(_, members)| platforms.iter().all(|p| members.iter().any(|(q, _)| q == p)))
            .map(|(_, members)| members[0].1)
            .collect();
        let events_trait = if common.is_empty() {
            String::new()
        } else {
            {
                // The method's name, unless a member has it.
                let members: Vec<String> = sides
                    .iter()
                    .flat_map(|(_, m)| {
                        m.functions.iter().map(|f| snake_bare(&f.js_name)).chain(
                            m.properties
                                .iter()
                                .flat_map(|p| [snake_bare(&p.js_name), format!("set_{}", snake_bare(&p.js_name))]),
                        )
                    })
                    .collect();
                let subscribe =
                    if members.iter().any(|m| m == "subscribe_all") { "subscribe_all_events" } else { "subscribe_all" };
                self.events_trait(&name, &common, subscribe)?
            }
        };

        let mut members = String::new();
        members.push_str(&events_trait);
        if !shared.is_empty() {
            writeln!(members, "\nimpl {name} {{{shared}}}").unwrap();
        }
        for platform in [Platform::Apple, Platform::Android] {
            if let Some(text) = only.get(&platform) {
                writeln!(members, "\n{} {{\n    impl {name} {{{}    }}\n}}", platform.gate(), indent(text)).unwrap();
            }
        }
        self.gated(out, on, |out| {
            out.push_str(&members);
            Ok(())
        })
    }

    /// `<Module>Events`, a trait with one method per event that does nothing until implemented, and
    /// `<Module>::subscribe_all`, which subscribes an implementation to every event and returns one guard. The trait
    /// is `<Module>EventHandlers` where a type of the manifests is already named `<Module>Events`. The method is
    /// `subscribe_all_events` where a member is named `subscribe_all`.
    fn events_trait(&self, name: &str, events: &[&Event], subscribe: &str) -> Result<String, String> {
        let taken = |candidate: &str| {
            self.records.contains_key(candidate)
                || self.enums.contains_key(candidate)
                || self.unions.contains_key(candidate)
                || self
                    .manifests
                    .iter()
                    .any(|m| m.modules.iter().any(|module| rust_type_name(&module.js_name) == candidate))
        };
        let trait_name =
            if taken(&format!("{name}Events")) { format!("{name}EventHandlers") } else { format!("{name}Events") };
        let methods: Vec<String> = events.iter().map(|e| snake(&e.js_name)).collect();
        let failed = if methods.iter().any(|m| m == "failed") { "event_failed" } else { "failed" };
        if failed == "event_failed" && methods.iter().any(|m| m == failed) {
            return Err(format!(
                "{name}: the events `failed` and `eventFailed` leave no name for `{trait_name}`'s method for an event that fails to decode: rename one"
            ));
        }
        let mut out = String::new();
        writeln!(out, "\n/// Every event of [`{name}`], one method each, which does nothing until implemented. Subscribe an implementation\n/// to all of them with [`{name}::{subscribe}`]: each method runs on the thread that sends its event.").unwrap();
        writeln!(out, "pub trait {trait_name}: Send + Sync + 'static {{").unwrap();
        for (event, method) in events.iter().zip(&methods) {
            let payload = owned(&event.payload)?;
            writeln!(out, "    /// Event `{}`.", event.js_name).unwrap();
            if payload == "()" {
                writeln!(out, "    fn {method}(&self) {{}}").unwrap();
            } else {
                writeln!(out, "    fn {method}(&self, payload: {payload}) {{\n        let _ = payload;\n    }}")
                    .unwrap();
            }
        }
        writeln!(out, "    /// An event whose payload failed to decode, named by its JavaScript name.").unwrap();
        writeln!(out, "    fn {failed}(&self, event: &'static str, error: rex::Error) {{\n        let _ = (event, error);\n    }}\n}}").unwrap();
        writeln!(out, "\nimpl {name} {{").unwrap();
        writeln!(out, "    /// Subscribes `events` to every event of the module. Dropping the one subscription it returns removes them all.").unwrap();
        writeln!(out, "    pub fn {subscribe}(&self, events: impl {trait_name}) -> rex::Result<rex::Subscription> {{")
            .unwrap();
        writeln!(out, "        let events = std::sync::Arc::new(events);").unwrap();
        writeln!(out, "        let subscriptions = vec![").unwrap();
        for (event, method) in events.iter().zip(&methods) {
            let call = if owned(&event.payload)? == "()" {
                format!("events.{method}()")
            } else {
                format!("events.{method}(payload)")
            };
            let ok = if owned(&event.payload)? == "()" { "Ok(())" } else { "Ok(payload)" };
            writeln!(
                out,
                "            {{\n                let events = events.clone();\n                self.on_{}(move |payload| match payload {{\n                    {ok} => {call},\n                    Err(error) => events.{failed}({:?}, error),\n                }})?\n            }},",
                snake_bare(&event.js_name),
                event.js_name
            )
            .unwrap();
        }
        writeln!(out, "        ];").unwrap();
        writeln!(out, "        Ok(rex::Subscription::from_fn(move || drop(subscriptions)))\n    }}\n}}").unwrap();
        Ok(out)
    }

    fn apple_binding(&self, out: &mut String, name: &str, module: &Module) -> Result<(), String> {
        let apple = module.apple.as_ref().expect("an Apple module has its vtable");
        writeln!(out, "\nimpl {name} {{").unwrap();
        writeln!(out, "    /// The Swift module's signature, which the vtable must report (the drift check).").unwrap();
        writeln!(out, "    pub const SIGNATURE: &'static str = {:?};\n}}", apple.signature).unwrap();

        // The Swift module, through its vtable. `unsafe extern`: the generated file compiles in an edition 2024 crate,
        // which rejects a plain `extern` block, as in the earlier editions (Rust 1.82 and later).
        let mut native = String::new();
        writeln!(native, "\nunsafe extern \"C\" {{\n    fn {}() -> *const rex::apple::VTable;\n}}", apple.symbol)
            .unwrap();
        writeln!(native, "\n#[doc(hidden)]\npub struct {name}Inner {{\n    module: rex::apple::Module,\n}}").unwrap();
        writeln!(
            native,
            r#"
impl {name} {{
    pub fn try_get() -> rex::Result<rex::Bound<{name}>> {{
        static MODULE: std::sync::OnceLock<rex::Result<{name}>> = std::sync::OnceLock::new();
        MODULE
            .get_or_init(|| unsafe {{
                rex::apple::Module::bind({symbol}(), Self::NAME, Self::SIGNATURE).map(|module| {name} {{ inner: {name}Inner {{ module }} }})
            }})
            .as_ref()
            .map(rex::Bound::from)
            .map_err(Clone::clone)
    }}

    /// The bound Swift module, for the runtime's generic calls.
    pub fn raw(&self) -> &rex::apple::Module {{
        &self.inner.module
    }}
}}"#,
            symbol = apple.symbol
        )
        .unwrap();
        writeln!(out, "\nrex::apple_native! {{{}}}", indent(&native)).unwrap();

        // A mock in its place (the `mock` feature): the members a test implements, and the listeners of its events.
        let mut mock = String::new();
        writeln!(
            mock,
            "\n/// `{name}` as a test implements it (`{name}::mock`, the `mock` feature of `rex`): a member it leaves out fails\n/// with `ERR_REX_NOT_MOCKED`.\n#[allow(unused_variables)]\npub trait {name}Mock: Send + Sync + 'static {{"
        )
        .unwrap();
        for function in &module.functions {
            let method = snake(&function.js_name);
            let parameters = function
                .parameters
                .iter()
                .map(|p| Ok(format!(", {}: {}", snake(&p.name), parameter(&p.ty)?)))
                .collect::<Result<String, String>>()?;
            let result = owned(&function.returns)?;
            let not_mocked = format!("rex::mock::not_mocked({name}::NAME, {:?})", function.js_name);
            if function.is_async {
                writeln!(mock, "    fn {method}(&self{parameters}) -> rex::AsyncCall<{result}> {{\n        rex::AsyncCall::ready(Err({not_mocked}))\n    }}").unwrap();
            } else {
                writeln!(
                    mock,
                    "    fn {method}(&self{parameters}) -> rex::Result<{result}> {{\n        Err({not_mocked})\n    }}"
                )
                .unwrap();
            }
        }
        for property in &module.properties {
            writeln!(
                mock,
                "    fn {}(&self) -> rex::Result<{}> {{\n        Err(rex::mock::not_mocked({name}::NAME, {:?}))\n    }}",
                snake(&property.js_name),
                owned(&property.ty)?,
                property.js_name
            )
            .unwrap();
        }
        writeln!(mock, "}}").unwrap();
        writeln!(mock, "\n#[doc(hidden)]\npub struct {name}Inner {{\n    mock: rex::mock::Slot<dyn {name}Mock>,")
            .unwrap();
        for event in &module.events {
            writeln!(
                mock,
                "    event_{}: rex::mock::Listeners<{}>,",
                snake_bare(&event.js_name),
                owned(&event.payload)?
            )
            .unwrap();
        }
        writeln!(mock, "}}").unwrap();
        let listeners: String = module
            .events
            .iter()
            .map(|event| format!(", event_{}: rex::mock::Listeners::new()", snake_bare(&event.js_name)))
            .collect();
        let scoped = module
            .events
            .iter()
            .map(|event| format!("&module.inner.event_{}", snake_bare(&event.js_name)))
            .collect::<Vec<_>>()
            .join(", ");
        writeln!(
            mock,
            r#"
impl {name} {{
    /// The module, which answers with the mock a test installed (`{name}::mock`).
    pub fn try_get() -> rex::Result<rex::Bound<{name}>> {{
        static MODULE: std::sync::OnceLock<{name}> = std::sync::OnceLock::new();
        Ok(rex::Bound::from(MODULE.get_or_init(|| {name} {{ inner: {name}Inner {{ mock: rex::mock::Slot::new(){listeners} }} }})))
    }}

    /// Makes `mock` answer every call of `{name}` until the returned guard drops, which puts back the mock before and
    /// removes the listeners subscribed since. Keep it for the whole test: `let _mock = {name}::mock(...);`. Tests that
    /// install mocks run one at a time ([`rex::mock::Mocked`]).
    pub fn mock(mock: impl {name}Mock) -> rex::mock::Mocked {{
        let module = Self::get();
        rex::mock::Mocked::install(&module.inner.mock, std::sync::Arc::new(mock), &[{scoped}])
    }}"#
        )
        .unwrap();
        for event in &module.events {
            let event_name = snake_bare(&event.js_name);
            // `emit_<event>`, or `emit_<event>_event` beside a member of that name, as for a Kotlin module.
            let emitter = mock_emitter(module, &event.js_name);
            let payload = owned(&event.payload)?;
            writeln!(
                mock,
                "\n    /// Sends `{}` to its Rust listeners on this thread, as the Swift module would.",
                event.js_name
            )
            .unwrap();
            if event.payload == Ty::Unit {
                writeln!(
                    mock,
                    "    pub fn {emitter}(&self) {{\n        self.inner.event_{event_name}.emit(());\n    }}"
                )
                .unwrap();
            } else {
                writeln!(mock, "    pub fn {emitter}(&self, payload: {payload}) {{\n        self.inner.event_{event_name}.emit(payload);\n    }}").unwrap();
            }
        }
        writeln!(mock, "}}").unwrap();
        writeln!(out, "\nrex::apple_mock! {{{}}}", indent(&mock)).unwrap();
        Ok(())
    }

    /// The Kotlin module's binding: through Rex's host on the Android backend (`rex::kotlin_native!`), or a mock
    /// (`rex::kotlin_mock!`) with the `mock` feature and wherever Kotlin can't run.
    fn android_binding(&self, out: &mut String, name: &str, module: &Module) -> Result<(), String> {
        let mut native = String::new();
        self.android_native_binding(&mut native, name, module);
        writeln!(out, "\nrex::kotlin_native! {{{}}}", indent(&native)).unwrap();
        let mut mock = String::new();
        mock_binding(&mut mock, name, module, Platform::Android)?;
        writeln!(out, "\nrex::kotlin_mock! {{{}}}", indent(&mock)).unwrap();
        Ok(())
    }

    fn android_native_binding(&self, out: &mut String, name: &str, module: &Module) {
        writeln!(out, "\n#[doc(hidden)]\npub struct {name}Inner {{\n    module: rex::android::Module,").unwrap();
        for f in &module.functions {
            writeln!(out, "    {}: rex::android::Function,", field_name(&f.js_name)).unwrap();
        }
        for p in &module.properties {
            writeln!(out, "    get_{}: rex::android::Function,", snake_bare(&p.js_name)).unwrap();
            if p.setter.is_some() {
                writeln!(out, "    set_{}: rex::android::Function,", snake_bare(&p.js_name)).unwrap();
            }
        }
        writeln!(out, "}}\n\nimpl {name} {{").unwrap();
        writeln!(out, "    /// What every member was generated against: (kind, name, `shape#fingerprint`).").unwrap();
        writeln!(out, "    pub const SIGNATURES: &'static [(rex::android::Kind, &'static str, &'static str)] = &[")
            .unwrap();
        for f in &module.functions {
            writeln!(out, "        (rex::android::Kind::Function, {:?}, {:?}),", f.js_name, f.binding.android())
                .unwrap();
        }
        for p in &module.properties {
            writeln!(out, "        (rex::android::Kind::Getter, {:?}, {:?}),", p.js_name, p.getter.android()).unwrap();
            if let Some(setter) = &p.setter {
                writeln!(out, "        (rex::android::Kind::Setter, {:?}, {:?}),", p.js_name, setter.android())
                    .unwrap();
            }
        }
        writeln!(out, "    ];\n\n    /// What every event payload was generated against: (event, fingerprint).")
            .unwrap();
        writeln!(out, "    pub const EVENTS: &'static [(&'static str, &'static str)] = &[").unwrap();
        for e in &module.events {
            writeln!(out, "        ({:?}, {:?}),", e.js_name, e.binding.fingerprint.as_deref().unwrap_or("")).unwrap();
        }
        writeln!(out, "    ];").unwrap();
        writeln!(
            out,
            r#"
    /// The module bound to the process's current host (`rex::android::host`), bound again when the host changes.
    /// Fails while no `RexHost` is started.
    pub fn try_get() -> rex::Result<rex::Bound<{name}>> {{
        static MODULE: rex::android::HostCache<{name}> = rex::android::HostCache::new();
        MODULE.get(Self::bind).map(rex::Bound::from)
    }}

    pub fn bind(host: &rex::android::Host) -> rex::Result<Self> {{
        Self::bind_as(host, Self::NAME)
    }}

    /// Binds every member once; a module that drifted from these bindings fails here, naming the member.
    pub fn bind_as(host: &rex::android::Host, name: &str) -> rex::Result<Self> {{
        let module = host.module(name)?;
        Ok({name} {{
            inner: {name}Inner {{"#
        )
        .unwrap();
        for f in &module.functions {
            writeln!(
                out,
                "                {}: module.bind(rex::android::Kind::Function, {:?}, {:?})?,",
                field_name(&f.js_name),
                f.js_name,
                f.binding.android()
            )
            .unwrap();
        }
        for p in &module.properties {
            writeln!(
                out,
                "                get_{}: module.bind(rex::android::Kind::Getter, {:?}, {:?})?,",
                snake_bare(&p.js_name),
                p.js_name,
                p.getter.android()
            )
            .unwrap();
            if let Some(setter) = &p.setter {
                writeln!(
                    out,
                    "                set_{}: module.bind(rex::android::Kind::Setter, {:?}, {:?})?,",
                    snake_bare(&p.js_name),
                    p.js_name,
                    setter.android()
                )
                .unwrap();
            }
        }
        writeln!(out, "                module,\n            }},\n        }})\n    }}").unwrap();
        writeln!(out, "\n    /// The bound Kotlin module, for the runtime's generic calls.\n    pub fn raw(&self) -> &rex::android::Module {{\n        &self.inner.module\n    }}\n}}").unwrap();
    }

    /// The method of a function, with each platform's body.
    fn function(&self, out: &mut String, _module: &str, members: &[(Platform, &Function)]) -> Result<(), String> {
        let (first_platform, first) = members[0];
        if members.len() > 1 {
            let texts: Vec<(Platform, String)> =
                members.iter().map(|(p, f)| (*p, function_canonical(f, self.by_platform[p]))).collect();
            if texts.iter().any(|(_, t)| *t != texts[0].1) {
                return Err(format!(
                    "declared differently: {}",
                    texts.iter().map(|(p, t)| format!("{} {t}", p.language())).collect::<Vec<_>>().join(", ")
                ));
            }
            if members.iter().any(|(_, f)| f.is_async != first.is_async) {
                return Err("async on one platform and not on the other".into());
            }
        }
        let method = snake(&first.js_name);
        let parameters = first
            .parameters
            .iter()
            .map(|p| Ok(format!(", {}: {}", snake(&p.name), parameter(&p.ty)?)))
            .collect::<Result<String, String>>()?;
        let result = owned(&first.returns)?;
        // A synchronous `@MainActor` Swift member: Rust's natural form is async (the call runs on the main queue and
        // works from any thread), and `<name>_now` calls it in place, which succeeds only on the main thread.
        if let [(Platform::Apple, function)] = members {
            if !function.is_async && function.binding.isolation.as_deref() == Some("MainActor") {
                let index = function.binding.index.ok_or("no vtable index in the Apple manifest")?;
                let encode = apple_arguments(&function.parameters)?;
                // A platform object the call lends must outlive the caller's borrow: the main queue runs it later.
                let kept: Vec<String> = function
                    .parameters
                    .iter()
                    .filter(|p| shared_ref(&p.ty).is_some())
                    .map(|p| format!("rex::apple::SharedRefArg::kept({})", snake(&p.name)))
                    .collect();
                // A platform object result is given by Swift and adopted when the call completes, as for any result.
                let now_call = apple_call_method(&function.returns, false)?;
                let on_main_call = match (shared_ref(&function.returns), kept.is_empty()) {
                    (None, true) => format!("call_on_main({index}, &arguments)"),
                    (None, false) => format!("call_on_main_keeping({index}, &arguments, vec![{}])", kept.join(", ")),
                    (Some(optional), _) => format!(
                        "call_on_main_{}shared_ref({index}, &arguments, vec![{}])",
                        if optional { "opt_" } else { "" },
                        kept.join(", ")
                    ),
                };
                writeln!(out, "\n    /// `{}`: synchronous and `@MainActor` in Swift, so this runs it on the main queue and resolves when it", first.js_name).unwrap();
                writeln!(out, "    /// has run. It completes only while the main thread's run loop runs: don't block that thread waiting for it.").unwrap();
                let arguments: Vec<String> = function.parameters.iter().map(|p| snake(&p.name)).collect();
                let arguments = arguments.join(", ");
                let mock = format!("self.inner.mock.get(Self::NAME, {:?})?.{method}({arguments})", first.js_name);
                let on_main = native_or_mock(
                    &format!("{encode}return self.inner.module.{on_main_call};"),
                    &format!("return rex::AsyncCall::ready((|| {mock})());"),
                );
                writeln!(
                    out,
                    "    pub fn {method}(&self{parameters}) -> rex::AsyncCall<{result}> {{\n{}    }}",
                    indent_body(&on_main)
                )
                .unwrap();
                writeln!(out, "\n    /// `{}` in place, on this thread: only on the main thread, else `ERR_REX_NOT_MAIN_THREAD` naming it.", first.js_name).unwrap();
                let now = native_or_mock(
                    &format!("{encode}return self.inner.module.{now_call}({index}, &arguments);"),
                    &format!("return {mock};"),
                );
                writeln!(
                    out,
                    "    pub fn {method}_now(&self{parameters}) -> rex::Result<{result}> {{\n{}    }}",
                    indent_body(&now)
                )
                .unwrap();
                return Ok(());
            }
        }
        let returns =
            if first.is_async { format!("rex::AsyncCall<{result}>") } else { format!("rex::Result<{result}>") };

        writeln!(
            out,
            "\n    /// `{}`{}.",
            first.js_name,
            if first.is_async { " (async: the call starts now; dropping the future cancels it)" } else { "" }
        )
        .unwrap();
        for (platform, function) in members {
            if let (Platform::Apple, Some(actor)) = (platform, &function.binding.isolation) {
                writeln!(out, "    ///\n    /// On Apple platforms it is isolated to `@{actor}`: the call hops to the actor, so it completes only while the\n    /// actor's executor runs (for `MainActor`, the main thread's run loop). Don't block that thread waiting for it.").unwrap();
            }
        }
        let _ = first_platform;
        writeln!(out, "    pub fn {method}(&self{parameters}) -> {returns} {{").unwrap();
        let gate = members.len() > 1;
        for (platform, function) in members {
            let body = match platform {
                Platform::Apple => {
                    let arguments: Vec<String> = function.parameters.iter().map(|p| snake(&p.name)).collect();
                    let call = format!("mock.{method}({})", arguments.join(", "));
                    let mock = if function.is_async {
                        format!("return match self.inner.mock.get(Self::NAME, {:?}) {{\n    Ok(mock) => {call},\n    Err(error) => rex::AsyncCall::ready(Err(error)),\n}};", function.js_name)
                    } else {
                        format!("let mock = self.inner.mock.get(Self::NAME, {:?})?;\nreturn {call};", function.js_name)
                    };
                    native_or_mock(
                        &self.apple_call(
                            function.binding.abi.as_deref().unwrap_or("buffer"),
                            function.binding.index,
                            &function.parameters,
                            &function.returns,
                            function.is_async,
                        )?,
                        &mock,
                    )
                }
                Platform::Android => kotlin_native_or_mock(
                    &android_call(
                        &field_name(&function.js_name),
                        &function.binding,
                        &function.parameters,
                        &function.returns,
                        function.is_async,
                    )?,
                    &mock_function_call(&method, function),
                ),
            };
            emit_body(out, *platform, gate, &body);
        }
        writeln!(out, "    }}").unwrap();
        Ok(())
    }

    fn getter(&self, out: &mut String, members: &[(Platform, &Property)]) -> Result<(), String> {
        let first = members[0].1;
        self.same_type(members.iter().map(|(p, m)| (*p, &m.ty)).collect())?;
        let method = snake(&first.js_name);
        writeln!(out, "\n    /// Property `{}`.", first.js_name).unwrap();
        writeln!(out, "    pub fn {method}(&self) -> rex::Result<{}> {{", owned(&first.ty)?).unwrap();
        let gate = members.len() > 1;
        for (platform, property) in members {
            let body = match platform {
                Platform::Apple => native_or_mock(
                    &self.apple_call(
                        property.getter.abi.as_deref().unwrap_or("buffer"),
                        property.getter.index,
                        &[],
                        &property.ty,
                        false,
                    )?,
                    &format!("return self.inner.mock.get(Self::NAME, {:?})?.{method}();", property.js_name),
                ),
                Platform::Android => kotlin_native_or_mock(
                    &android_call(
                        &format!("get_{}", snake_bare(&property.js_name)),
                        &property.getter,
                        &[],
                        &property.ty,
                        false,
                    )?,
                    &format!("return self.inner.mock.get(Self::NAME, {:?})?.{method}();", property.js_name),
                ),
            };
            emit_body(out, *platform, gate, &body);
        }
        writeln!(out, "    }}").unwrap();
        Ok(())
    }

    fn setter(&self, out: &mut String, members: &[(Platform, &Property)]) -> Result<(), String> {
        let first = members[0].1;
        writeln!(out, "\n    /// Sets property `{}`.", first.js_name).unwrap();
        writeln!(
            out,
            "    pub fn set_{}(&self, value: {}) -> rex::Result<()> {{",
            snake_bare(&first.js_name),
            parameter(&first.ty)?
        )
        .unwrap();
        let gate = members.len() > 1;
        for (platform, property) in members {
            let parameters = [model::Parameter { name: "value".into(), ty: property.ty.clone() }];
            let body = match platform {
                Platform::Android => kotlin_native_or_mock(
                    &android_call(
                        &format!("set_{}", snake_bare(&property.js_name)),
                        property.setter.as_ref().unwrap(),
                        &parameters,
                        &Ty::Unit,
                        false,
                    )?,
                    &format!(
                        "return self.inner.mock.get(Self::NAME, {:?})?.set_{}(value);",
                        property.js_name,
                        snake_bare(&property.js_name)
                    ),
                ),
                Platform::Apple => return Err("Swift properties are read-only from Rust".into()),
            };
            emit_body(out, *platform, gate, &body);
        }
        writeln!(out, "    }}").unwrap();
        Ok(())
    }

    fn event(&self, out: &mut String, members: &[(Platform, &Event)]) -> Result<(), String> {
        let first = members[0].1;
        self.same_type(members.iter().map(|(p, m)| (*p, &m.payload)).collect())?;
        let payload = owned(&first.payload)?;
        writeln!(out, "\n    /// Event `{}`: the handler runs on the thread that sends it, with the payload or the error of decoding it.", first.js_name).unwrap();
        writeln!(out, "    /// Dropping the subscription removes the handler; no call starts after that.").unwrap();
        writeln!(
            out,
            "    pub fn on_{}<F: Fn(rex::Result<{payload}>) + Send + Sync + 'static>(&self, handler: F) -> rex::Result<rex::Subscription> {{",
            snake_bare(&first.js_name)
        )
        .unwrap();
        let gate = members.len() > 1;
        for (platform, event) in members {
            let body = match platform {
                Platform::Apple => native_or_mock(
                    &format!("return Ok(self.inner.module.subscribe::<{payload}, F>({:?}, handler));", event.js_name),
                    &format!("return Ok(self.inner.event_{}.subscribe(handler));", snake_bare(&event.js_name)),
                ),
                Platform::Android => kotlin_native_or_mock(
                    &format!(
                        "return self.inner.module.subscribe::<{payload}, F>({:?}, {:?}, handler);",
                        event.js_name,
                        event.binding.fingerprint.as_deref().unwrap_or("")
                    ),
                    &format!("return Ok(self.inner.event_{}.subscribe(handler));", snake_bare(&event.js_name)),
                ),
            };
            emit_body(out, *platform, gate, &body);
        }
        writeln!(out, "    }}").unwrap();
        Ok(())
    }

    fn same_type(&self, types: Vec<(Platform, &Ty)>) -> Result<(), String> {
        let texts: Vec<(Platform, String)> =
            types.iter().map(|(p, t)| (*p, canonical(t, self.by_platform[p]))).collect();
        if texts.iter().all(|(_, t)| *t == texts[0].1) {
            return Ok(());
        }
        Err(format!(
            "declared differently: {}",
            texts.iter().map(|(p, t)| format!("{} {t}", p.language())).collect::<Vec<_>>().join(", ")
        ))
    }

    /// The Apple body: a direct call with C scalars, or encoded arguments through a buffer or async thunk.
    fn apple_call(
        &self,
        abi: &str,
        index: Option<usize>,
        parameters: &[model::Parameter],
        returns: &Ty,
        is_async: bool,
    ) -> Result<String, String> {
        let index = index.ok_or("no vtable index in the Apple manifest")?;
        let mut body = String::new();
        match abi {
            "direct" => {
                let c_parameters: String =
                    parameters.iter().map(|p| owned(&p.ty).map(|t| format!(", {t}"))).collect::<Result<_, _>>()?;
                let c_return = if *returns == Ty::Unit { String::new() } else { format!(" -> {}", owned(returns)?) };
                let arguments: String = parameters.iter().map(|p| format!(", {}", snake(&p.name))).collect();
                writeln!(body, "let thunk: extern \"C\" fn(*const std::ffi::c_void{c_parameters}){c_return} = unsafe {{ std::mem::transmute(self.inner.module.entry({index})) }};").unwrap();
                write!(body, "return Ok(thunk(self.inner.module.instance(){arguments}));").unwrap();
            }
            "buffer" | "async" => {
                body.push_str(&apple_arguments(parameters)?);
                let is_async = is_async || abi == "async";
                write!(
                    body,
                    "return self.inner.module.{}({index}, &arguments);",
                    apple_call_method(returns, is_async)?
                )
                .unwrap();
            }
            other => return Err(format!("unknown Apple ABI '{other}'")),
        }
        Ok(body)
    }
}

/// Whether a type is a platform object at its top: `Some(false)` for `SharedRef`, `Some(true)` for `SharedRef?`.
fn shared_ref(ty: &Ty) -> Option<bool> {
    match ty {
        Ty::SharedRef(_) => Some(false),
        Ty::Optional(inner) if matches!(**inner, Ty::SharedRef(_)) => Some(true),
        _ => None,
    }
}

fn contains_shared_ref(ty: &Ty) -> bool {
    match ty {
        Ty::SharedRef(_) => true,
        Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => contains_shared_ref(inner),
        Ty::Function { parameters, result, .. } => {
            parameters.iter().any(contains_shared_ref) || contains_shared_ref(result)
        }
        _ => false,
    }
}

/// The Apple statements that encode a member's arguments into `arguments`: each value in Expo's binary format, and each
/// platform object lent (`rex::apple::lend`), since the call borrows it.
fn apple_arguments(parameters: &[model::Parameter]) -> Result<String, String> {
    let mut body = String::from("let mut arguments = rex::Writer::new();\n");
    for p in parameters {
        if shared_ref(&p.ty).is_some() {
            writeln!(body, "rex::apple::lend({}, &mut arguments);", snake(&p.name)).unwrap();
        } else if contains_shared_ref(&p.ty) && !matches!(p.ty, Ty::Function { .. }) {
            return Err(format!("the parameter {} holds a SharedRef inside another type, which can't cross", p.name));
        } else {
            writeln!(body, "rex::Encode::encode(&{}, &mut arguments);", snake(&p.name)).unwrap();
        }
    }
    Ok(body)
}

/// The `rex::apple::Module` method that calls a buffer or async member returning `returns`: a platform object is
/// given, and the result adopts it.
fn apple_call_method(returns: &Ty, is_async: bool) -> Result<&'static str, String> {
    Ok(match (shared_ref(returns), is_async) {
        (None, _) if contains_shared_ref(returns) => {
            return Err("a SharedRef inside another type can't be a result".into());
        }
        (None, false) => "call",
        (None, true) => "call_async",
        (Some(false), true) => "call_async_shared_ref",
        (Some(true), true) => "call_async_opt_shared_ref",
        (Some(false), false) => "call_shared_ref",
        (Some(true), false) => "call_opt_shared_ref",
    })
}

fn push<'m, T>(list: &mut Vec<(&'m str, Vec<(Platform, &'m T)>)>, name: &'m str, member: (Platform, &'m T)) {
    match list.iter_mut().find(|(n, _)| *n == name) {
        Some((_, members)) => members.push(member),
        None => list.push((name, vec![member])),
    }
}

/// Puts a member's methods with the shared ones, or with one platform's when only that platform has the member.
fn place(
    shared: &mut String,
    only: &mut HashMap<Platform, String>,
    platforms: Vec<Platform>,
    module: On,
    text: String,
) {
    match (module, platforms.len()) {
        (On::Both, 1) => only.entry(platforms[0]).or_default().push_str(&text),
        _ => shared.push_str(&text),
    }
}

/// An Apple method body: the call through the vtable, or with the `mock` feature the call to the mock.
fn native_or_mock(native: &str, mock: &str) -> String {
    format!("rex::apple_native! {{{}}}\nrex::apple_mock! {{{}}}", indent(native), indent(mock))
}

/// A Kotlin method body: the call through Rex's host, or where Kotlin modules are mocks the call to the mock.
fn kotlin_native_or_mock(native: &str, mock: &str) -> String {
    format!("rex::kotlin_native! {{{}}}\nrex::kotlin_mock! {{{}}}", indent(native), indent(mock))
}

/// A function's call to the installed mock, or `ERR_REX_NOT_MOCKED` when none is.
fn mock_function_call(method: &str, function: &Function) -> String {
    let arguments: Vec<String> = function.parameters.iter().map(|p| snake(&p.name)).collect();
    let call = format!("mock.{method}({})", arguments.join(", "));
    if function.is_async {
        format!("return match self.inner.mock.get(Self::NAME, {:?}) {{\n    Ok(mock) => {call},\n    Err(error) => rex::AsyncCall::ready(Err(error)),\n}};", function.js_name)
    } else {
        format!("let mock = self.inner.mock.get(Self::NAME, {:?})?;\nreturn {call};", function.js_name)
    }
}

/// The method of a mocked module (Kotlin or Swift) that sends an event: `emit_<event>`, or `emit_<event>_event` when the module
/// has a member of that name (`emitTick` beside the event `tick`).
fn mock_emitter(module: &Module, event: &str) -> String {
    let emit = format!("emit_{}", snake_bare(event));
    let taken = module.functions.iter().any(|f| snake(&f.js_name) == emit)
        || module
            .properties
            .iter()
            .any(|p| snake(&p.js_name) == emit || format!("set_{}", snake_bare(&p.js_name)) == emit);
    if taken {
        format!("{emit}_event")
    } else {
        emit
    }
}

/// The names the generated API of every module takes for itself, on some backend or under mocks: a member whose Rust
/// name is one of them would define it twice (E0592). Refused on every backend alike, so a module that generates on one
/// generates on all.
const RESERVED: &[(&str, &str)] = &[
    ("get", "`get()`, the bound module"),
    ("try_get", "`try_get()`, the bound module or its error"),
    ("bind", "`bind(host)`, Android's binding to a host"),
    ("bind_as", "`bind_as(host, name)`, Android's binding under another name"),
    ("raw", "`raw()`, the native module for generic calls"),
    ("mock", "`mock(fake)`, which installs a mock"),
];

/// Fails when two of a module's generated methods would share a Rust name, or a member would take a [`RESERVED`] one:
/// a member's own method, a property's `set_<name>`, a sync `@MainActor` member's `<name>_now` and an event's
/// `on_<name>`. `subscribe_all` and `emit_<event>` give way to a member instead (`subscribe_all_events`,
/// `emit_<event>_event`).
fn check_rust_names(
    module: &str,
    functions: &[(&str, Vec<(Platform, &Function)>)],
    properties: &[(&str, Vec<(Platform, &Property)>)],
    events: &[(&str, Vec<(Platform, &Event)>)],
) -> Result<(), String> {
    let mut taken: Vec<(String, String)> = Vec::new();
    let mut claim = |rust: String, what: String| -> Result<(), String> {
        if let Some((_, reserved)) = RESERVED.iter().find(|(name, _)| *name == rust) {
            let all: Vec<&str> = RESERVED.iter().map(|(name, _)| *name).collect();
            return Err(format!(
                "{module}: {what} would be `{module}::{rust}` in Rust, which every module's generated API has \
                 ({reserved}). Rename the member: these names are reserved on every backend and under mocks: {}",
                all.join(", ")
            ));
        }
        if let Some((_, other)) = taken.iter().find(|(name, _)| *name == rust) {
            return Err(format!("{module}: {what} and {other} would both be `{module}::{rust}` in Rust: rename one"));
        }
        taken.push((rust, what));
        Ok(())
    };
    for (js, members) in functions {
        claim(snake_bare(js), format!("member `{js}`"))?;
        let main_sync = matches!(members.as_slice(), [(Platform::Apple, f)]
            if !f.is_async && f.binding.isolation.as_deref() == Some("MainActor"));
        if main_sync {
            claim(format!("{}_now", snake_bare(js)), format!("the in-place form of `@MainActor` member `{js}`"))?;
        }
    }
    for (js, members) in properties {
        claim(snake_bare(js), format!("property `{js}`"))?;
        if members.iter().any(|(_, p)| p.setter.is_some()) {
            claim(format!("set_{}", snake_bare(js)), format!("the setter of property `{js}`"))?;
        }
    }
    // A member's own name, which `subscribe_all` and `emit_<event>` give way to.
    let member = |rust: &str| {
        functions.iter().any(|(js, _)| snake_bare(js) == rust)
            || properties.iter().any(|(js, members)| {
                snake_bare(js) == rust
                    || (members.iter().any(|(_, p)| p.setter.is_some()) && format!("set_{}", snake_bare(js)) == rust)
            })
    };
    for (js, _) in events {
        claim(format!("on_{}", snake_bare(js)), format!("the subscription to event `{js}`"))?;
        let emit = format!("emit_{}", snake_bare(js));
        let emit = if member(&emit) { format!("{emit}_event") } else { emit };
        claim(emit, format!("the mock's sender of event `{js}`"))?;
    }
    if !events.is_empty() {
        let subscribe = if member("subscribe_all") { "subscribe_all_events" } else { "subscribe_all" };
        claim(subscribe.to_string(), "the subscription to every event".to_string())?;
    }
    Ok(())
}

/// A module as a test implements it: the `<Module>Mock` trait (one method per member, each failing with
/// `ERR_REX_NOT_MOCKED` until implemented), the instance that answers with the installed mock, `<Module>::mock`, and
/// `emit_<event>` for each event.
fn mock_binding(out: &mut String, name: &str, module: &Module, platform: Platform) -> Result<(), String> {
    writeln!(
        out,
        "\n/// `{name}` as a test implements it (`{name}::mock`): a member it leaves out fails with `ERR_REX_NOT_MOCKED`.\n#[allow(unused_variables)]\npub trait {name}Mock: Send + Sync + 'static {{"
    )
    .unwrap();
    for function in &module.functions {
        let method = snake(&function.js_name);
        let parameters = function
            .parameters
            .iter()
            .map(|p| Ok(format!(", {}: {}", snake(&p.name), parameter(&p.ty)?)))
            .collect::<Result<String, String>>()?;
        let result = owned(&function.returns)?;
        let not_mocked = format!("rex::mock::not_mocked({name}::NAME, {:?})", function.js_name);
        writeln!(out, "    /// `{}`.", function.js_name).unwrap();
        if function.is_async {
            writeln!(out, "    fn {method}(&self{parameters}) -> rex::AsyncCall<{result}> {{\n        rex::AsyncCall::ready(Err({not_mocked}))\n    }}").unwrap();
        } else {
            writeln!(
                out,
                "    fn {method}(&self{parameters}) -> rex::Result<{result}> {{\n        Err({not_mocked})\n    }}"
            )
            .unwrap();
        }
    }
    for property in &module.properties {
        let not_mocked = format!("rex::mock::not_mocked({name}::NAME, {:?})", property.js_name);
        writeln!(
            out,
            "    /// Property `{}`.\n    fn {}(&self) -> rex::Result<{}> {{\n        Err({not_mocked})\n    }}",
            property.js_name,
            snake(&property.js_name),
            owned(&property.ty)?
        )
        .unwrap();
        if property.setter.is_some() {
            writeln!(
                out,
                "    /// Sets property `{}`.\n    fn set_{}(&self, value: {}) -> rex::Result<()> {{\n        Err({not_mocked})\n    }}",
                property.js_name,
                snake_bare(&property.js_name),
                parameter(&property.ty)?
            )
            .unwrap();
        }
    }
    writeln!(out, "}}").unwrap();
    writeln!(out, "\n#[doc(hidden)]\npub struct {name}Inner {{\n    mock: rex::mock::Slot<dyn {name}Mock>,").unwrap();
    for event in &module.events {
        writeln!(out, "    event_{}: rex::mock::Listeners<{}>,", snake_bare(&event.js_name), owned(&event.payload)?)
            .unwrap();
    }
    writeln!(out, "}}").unwrap();
    let listeners: String = module
        .events
        .iter()
        .map(|event| format!(", event_{}: rex::mock::Listeners::new()", snake_bare(&event.js_name)))
        .collect();
    let scoped = module
        .events
        .iter()
        .map(|event| format!("&module.inner.event_{}", snake_bare(&event.js_name)))
        .collect::<Vec<_>>()
        .join(", ");
    writeln!(
        out,
        r#"
impl {name} {{
    /// The module, which answers with the mock a test installed (`{name}::mock`).
    pub fn try_get() -> rex::Result<rex::Bound<{name}>> {{
        static MODULE: rex::mock::Instance<{name}> = rex::mock::Instance::new();
        Ok(MODULE.get(|| {name} {{ inner: {name}Inner {{ mock: rex::mock::Slot::new(){listeners} }} }}))
    }}

    /// Makes `mock` answer every call of `{name}` until the returned guard drops, which puts back the mock before and
    /// removes the listeners subscribed since. Keep it for the whole test: `let _mock = {name}::mock(...);`. Tests that
    /// install mocks run one at a time ([`rex::mock::Mocked`]).
    pub fn mock(mock: impl {name}Mock) -> rex::mock::Mocked {{
        let module = Self::get();
        rex::mock::Mocked::install(&module.inner.mock, std::sync::Arc::new(mock), &[{scoped}])
    }}"#
    )
    .unwrap();
    for event in &module.events {
        let event_name = snake_bare(&event.js_name);
        let emit = mock_emitter(module, &event.js_name);
        writeln!(
            out,
            "\n    /// Sends `{}` to its Rust listeners on this thread, as the {} module would.",
            event.js_name,
            platform.language()
        )
        .unwrap();
        if event.payload == Ty::Unit {
            writeln!(out, "    pub fn {emit}(&self) {{\n        self.inner.event_{event_name}.emit(());\n    }}")
                .unwrap();
        } else {
            writeln!(
                out,
                "    pub fn {emit}(&self, payload: {}) {{\n        self.inner.event_{event_name}.emit(payload);\n    }}",
                owned(&event.payload)?
            )
            .unwrap();
        }
    }
    writeln!(out, "}}").unwrap();
    Ok(())
}

/// A body's lines, indented into a method.
fn indent_body(body: &str) -> String {
    body.lines().map(|line| if line.is_empty() { "\n".to_string() } else { format!("        {line}\n") }).collect()
}

/// A method body: alone, or inside its platform's gate when the method has a body per platform.
fn emit_body(out: &mut String, platform: Platform, gate: bool, body: &str) {
    if gate {
        writeln!(out, "        {} {{", platform.gate()).unwrap();
        for line in body.lines() {
            writeln!(out, "            {line}").unwrap();
        }
        writeln!(out, "        }}").unwrap();
    } else {
        for line in body.lines() {
            writeln!(out, "        {line}").unwrap();
        }
    }
}

/// The Android body: one JNI slot per argument by its shape code, then the result by the shape's last code.
fn android_call(
    function: &str,
    binding: &Binding,
    parameters: &[model::Parameter],
    returns: &Ty,
    is_async: bool,
) -> Result<String, String> {
    let shape = binding.shape.as_deref().ok_or("no shape in the Android manifest")?;
    let codes: Vec<char> = shape
        .split_once('(')
        .and_then(|(_, rest)| rest.split_once(')'))
        .map(|(args, _)| args.chars().collect())
        .unwrap_or_default();
    if codes.len() != parameters.len() {
        return Err(format!("the shape {shape} has {} arguments, the member {}", codes.len(), parameters.len()));
    }
    let mut call = format!("rex::android::Call::new(&self.inner.{function})");
    for (code, p) in codes.iter().zip(parameters) {
        let name = snake(&p.name);
        call.push_str(&match code {
            'Z' => format!(".bool({name})"),
            'I' => format!(".int({name})"),
            'J' => format!(".long({name})"),
            'F' => format!(".float({name})"),
            'D' => format!(".double({name})"),
            'b' => format!(".arg(&{name})"),
            'f' => format!(".closure({name})"),
            'B' => format!(".bytes({name})"),
            'N' | 'G' | 'R' | 'U' | 'O' => format!(".array({name})"),
            'X' => format!(".buffer({name})"),
            'P' => format!(".shared_ref({name})"),
            other => return Err(format!("no Rust argument for the shape code {other}")),
        });
    }
    if is_async {
        return Ok(format!("return {call}.start::<{}>();", owned(returns)?));
    }
    let result = shape.chars().last().unwrap_or('V');
    Ok(match result {
        'V' => format!("return {call}.invoke().map(|outcome| outcome.unit());"),
        'Z' => format!("return {call}.invoke().map(|outcome| outcome.bool());"),
        'I' => format!("return {call}.invoke().map(|outcome| outcome.int());"),
        'J' => format!("return {call}.invoke().map(|outcome| outcome.long());"),
        'F' => format!("return {call}.invoke().map(|outcome| outcome.float());"),
        'D' => format!("return {call}.invoke().map(|outcome| outcome.double());"),
        'S' if matches!(returns, Ty::Optional(_)) => format!("return {call}.invoke()?.opt_string();"),
        'S' => format!("return {call}.invoke()?.string();"),
        'b' => format!("return {call}.invoke()?.decode();"),
        'B' => format!("return {call}.invoke()?.byte_array();"),
        'X' => format!("return {call}.invoke()?.buffer();"),
        'P' if matches!(returns, Ty::Optional(_)) => {
            format!("return {call}.invoke().map(|outcome| outcome.opt_shared_ref());")
        }
        'P' => format!("return {call}.invoke()?.shared_ref();"),
        other => return Err(format!("no Rust result for the shape code {other}")),
    })
}

// MARK: - Rust types

/// The owned Rust type.
pub fn owned(ty: &Ty) -> Result<String, String> {
    Ok(match ty {
        Ty::Bool => "bool".into(),
        Ty::I8 => "i8".into(),
        Ty::I16 => "i16".into(),
        Ty::I32 => "i32".into(),
        Ty::I64 => "i64".into(),
        Ty::U8 => "u8".into(),
        Ty::U16 => "u16".into(),
        Ty::U32 => "u32".into(),
        Ty::U64 => "u64".into(),
        Ty::F32 => "f32".into(),
        Ty::F64 => "f64".into(),
        Ty::String => "String".into(),
        Ty::Bytes => "Vec<u8>".into(),
        Ty::Url => "rex::Url".into(),
        Ty::Date => "rex::Date".into(),
        Ty::Unit => "()".into(),
        Ty::Optional(inner) => format!("Option<{}>", owned(inner)?),
        Ty::List(inner) => format!("Vec<{}>", owned(inner)?),
        Ty::Map(inner) => format!("std::collections::HashMap<String, {}>", owned(inner)?),
        Ty::Record(name) | Ty::Enum(name) | Ty::Union(name) => rust_type_name(name),
        Ty::Buffer => "rex::RexBuffer".into(),
        Ty::SharedRef(_) => "rex::SharedRef".into(),
        Ty::Activity => "rex::ActivityId".into(),
        Ty::Function { .. } => return Err("a closure is a parameter only, not a value".into()),
    })
}

/// The type a method takes: scalars and enums by value, a string as `&str`, a list as a slice, the rest borrowed.
pub fn parameter(ty: &Ty) -> Result<String, String> {
    Ok(match ty {
        t if t.is_scalar() => owned(t)?,
        Ty::Enum(_) | Ty::Date | Ty::Activity => owned(ty)?,
        Ty::String => "&str".into(),
        Ty::Bytes => "&[u8]".into(),
        Ty::List(inner) => format!("&[{}]", owned(inner)?),
        Ty::Optional(inner) => match &**inner {
            Ty::String => "Option<&str>".into(),
            t if t.is_scalar() || matches!(t, Ty::Enum(_) | Ty::Date | Ty::Activity) => {
                format!("Option<{}>", owned(t)?)
            }
            t => format!("Option<&{}>", owned(t)?),
        },
        Ty::Function { parameters, result, is_async } => {
            let mut arguments = parameters.iter().map(owned).collect::<Result<Vec<_>, _>>()?.join(", ");
            if parameters.len() == 1 {
                arguments.push(',');
            }
            let kind = if *is_async { "AsyncClosure" } else { "Closure" };
            format!("&rex::{kind}<({arguments}), {}>", owned(result)?)
        }
        other => format!("&{}", owned(other)?),
    })
}

// MARK: - The canonical text

/// The platform-neutral text of a type (DESIGN.md, "The manifest"), which both platforms must agree on: widths by
/// name (`i32`, `i64`), records, enums and unions inlined, so a changed field anywhere changes the text.
pub fn canonical(ty: &Ty, manifest: &Manifest) -> String {
    let mut out = String::new();
    write_canonical(&mut out, ty, manifest, &mut Vec::new());
    out
}

fn write_canonical(out: &mut String, ty: &Ty, manifest: &Manifest, open: &mut Vec<String>) {
    match ty {
        Ty::Bool => out.push_str("bool"),
        Ty::I8 => out.push_str("i8"),
        Ty::I16 => out.push_str("i16"),
        Ty::I32 => out.push_str("i32"),
        Ty::I64 => out.push_str("i64"),
        // A list of bytes and a byte string cross alike.
        Ty::U8 => out.push_str("u8"),
        Ty::U16 => out.push_str("u16"),
        Ty::U32 => out.push_str("u32"),
        Ty::U64 => out.push_str("u64"),
        Ty::F32 => out.push_str("f32"),
        Ty::F64 => out.push_str("f64"),
        Ty::String => out.push_str("string"),
        Ty::Bytes => out.push_str("bytes"),
        Ty::List(inner) if **inner == Ty::U8 => out.push_str("bytes"),
        Ty::Url => out.push_str("url"),
        Ty::Date => out.push_str("date"),
        Ty::Unit => out.push_str("()"),
        Ty::Buffer => out.push_str("buffer"),
        // The carried class is each platform's own (a Surface, a CAMetalLayer): only that it is an object is shared.
        Ty::SharedRef(_) => out.push_str("ref"),
        Ty::Activity => out.push_str("activity"),
        Ty::Optional(inner) => {
            write_canonical(out, inner, manifest, open);
            out.push('?');
        }
        Ty::List(inner) => {
            out.push('[');
            write_canonical(out, inner, manifest, open);
            out.push(']');
        }
        Ty::Map(inner) => {
            out.push_str("{string:");
            write_canonical(out, inner, manifest, open);
            out.push('}');
        }
        Ty::Function { parameters, result, is_async } => {
            out.push_str(if *is_async { "async fn(" } else { "fn(" });
            for (index, p) in parameters.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                write_canonical(out, p, manifest, open);
            }
            out.push_str(")->");
            write_canonical(out, result, manifest, open);
        }
        Ty::Record(name) => {
            out.push_str(name);
            if open.contains(name) {
                return;
            }
            let Some(record) = manifest.records.iter().find(|r| r.name == *name) else { return };
            open.push(name.clone());
            out.push('{');
            for (index, field) in record.fields.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                out.push_str(&snake_bare(&field.name));
                out.push(':');
                write_canonical(out, &field.ty, manifest, open);
                if field.optional_on_wire {
                    out.push('?');
                }
            }
            out.push('}');
            open.pop();
        }
        Ty::Enum(name) => {
            out.push_str(name);
            if let Some(enumeration) = manifest.enums.iter().find(|e| e.name == *name) {
                let raws: Vec<&str> = enumeration.cases.iter().map(|(_, raw)| raw.as_str()).collect();
                out.push('{');
                out.push_str(&raws.join("|"));
                out.push('}');
            }
        }
        Ty::Union(name) => {
            out.push_str(name);
            // A union inside itself (a case holding a list or map of it) by name only, as a record.
            if open.contains(name) {
                return;
            }
            if let Some(union) = manifest.unions.iter().find(|u| u.name == *name) {
                open.push(name.clone());
                out.push('(');
                for (index, (member, ty)) in union.members.iter().enumerate() {
                    if index > 0 {
                        out.push('|');
                    }
                    // By the Rust variant's name: Swift's case `at` and Kotlin's class `At` are one member.
                    out.push_str(&pascal(member));
                    out.push(':');
                    match ty {
                        Some(ty) => write_canonical(out, ty, manifest, open),
                        None => out.push_str("tag"),
                    }
                }
                out.push(')');
                open.pop();
            }
        }
    }
}

/// The canonical text of a function: `async (A,B)->R` or `(A,B)->R`.
pub fn function_canonical(function: &Function, manifest: &Manifest) -> String {
    let parameters: Vec<String> = function.parameters.iter().map(|p| canonical(&p.ty, manifest)).collect();
    format!(
        "{}({})->{}",
        if function.is_async { "async " } else { "" },
        parameters.join(","),
        canonical(&function.returns, manifest)
    )
}

// MARK: - Names

fn indent(text: &str) -> String {
    let mut out = String::from("\n");
    for line in text.trim_matches('\n').lines() {
        if line.is_empty() {
            out.push('\n');
        } else {
            writeln!(out, "    {line}").unwrap();
        }
    }
    out
}

/// The Rust type name of a record, enum, union or module.
pub(crate) fn rust_type_name(name: &str) -> String {
    let name = name.rsplit('.').next().unwrap_or(name);
    let mut out = String::new();
    let mut upper = true;
    for c in name.chars() {
        if c == '_' || c == '-' || c == ' ' {
            upper = true;
        } else if upper {
            out.extend(c.to_uppercase());
            upper = false;
        } else {
            out.push(c);
        }
    }
    out
}

/// An enum case or union member as a Rust variant: `FAST` and `fast` both become `Fast`.
pub(crate) fn pascal(name: &str) -> String {
    if name.chars().all(|c| c.is_uppercase() || c == '_' || c.is_ascii_digit()) {
        name.to_lowercase()
            .split('_')
            .map(|part| {
                let mut chars = part.chars();
                chars.next().map(|first| first.to_uppercase().chain(chars).collect::<String>()).unwrap_or_default()
            })
            .collect()
    } else {
        rust_type_name(name)
    }
}

const KEYWORDS: &[&str] = &[
    "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern", "fn", "for", "if",
    "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return", "static", "struct", "trait",
    "type", "unsafe", "use", "where", "while",
];

/// snake_case, without escaping keywords.
fn snake_bare(name: &str) -> String {
    let chars: Vec<char> = name.chars().collect();
    let mut out = String::new();
    for (index, c) in chars.iter().enumerate() {
        if c.is_uppercase() {
            let after_lower = index > 0 && (chars[index - 1].is_lowercase() || chars[index - 1].is_ascii_digit());
            let acronym_end =
                index > 0 && chars[index - 1].is_uppercase() && chars.get(index + 1).is_some_and(|n| n.is_lowercase());
            if after_lower || acronym_end {
                out.push('_');
            }
            out.extend(c.to_lowercase());
        } else {
            out.push(*c);
        }
    }
    out
}

/// snake_case, a raw identifier when it is a keyword.
pub(crate) fn snake(name: &str) -> String {
    let snake = snake_bare(name);
    if KEYWORDS.contains(&snake.as_str()) || snake == "self" {
        format!("r#{snake}")
    } else {
        snake
    }
}

/// The Android binding's field for a function.
fn field_name(js_name: &str) -> String {
    format!("f_{}", snake_bare(js_name))
}

// MARK: - Rust-declared records

/// A field of a record that Rust declares, by its Rust type.
pub struct RustField<'a> {
    pub name: &'a str,
    pub rust_type: &'a str,
}

/// The Swift `@RexRecord` for a record that Rust declares (the authority for shared types): the same fields in the
/// same order, so both sides encode it alike, and a default for each field, which Expo's `@Record` needs for
/// `init()`. The Swift source is generated into the module's package and checked in; `rex-apple-scan` then reads it
/// back like any record, and the bind-time signature check covers it.
pub fn swift_record(name: &str, fields: &[RustField<'_>]) -> Result<String, String> {
    let mut out = String::new();
    out.push_str("// Generated by rex-codegen from the Rust declaration. Don't edit.\nimport RexCore\n\n");
    out.push_str(&format!("@RexRecord\nnonisolated public struct {name} {{\n"));
    for field in fields {
        let (swift, default) = swift_type(field.rust_type)?;
        out.push_str(&format!("  public var {}: {swift} = {default}\n", lower_camel(field.name)));
    }
    out.push_str("}\n");
    Ok(out)
}

fn swift_type(rust: &str) -> Result<(String, String), String> {
    let rust = rust.trim();
    if let Some(inner) = rust.strip_prefix("Option<").and_then(|r| r.strip_suffix('>')) {
        let (swift, _) = swift_type(inner)?;
        return Ok((format!("{swift}?"), "nil".into()));
    }
    if rust == "Vec<u8>" {
        return Ok(("Data".into(), "Data()".into()));
    }
    if let Some(inner) = rust.strip_prefix("Vec<").and_then(|r| r.strip_suffix('>')) {
        let (swift, _) = swift_type(inner)?;
        return Ok((format!("[{swift}]"), "[]".into()));
    }
    if let Some(inner) = rust.strip_prefix("HashMap<String,").and_then(|r| r.strip_suffix('>')) {
        let (swift, _) = swift_type(inner)?;
        return Ok((format!("[String: {swift}]"), "[:]".into()));
    }
    let (swift, default) = match rust {
        "bool" => ("Bool", "false"),
        "i8" => ("Int8", "0"),
        "i16" => ("Int16", "0"),
        "i32" => ("Int32", "0"),
        "i64" => ("Int", "0"),
        "u8" => ("UInt8", "0"),
        "u16" => ("UInt16", "0"),
        "u32" => ("UInt32", "0"),
        "u64" => ("UInt", "0"),
        "f32" => ("Float", "0"),
        "f64" => ("Double", "0"),
        "String" => ("String", "\"\""),
        "rex::Url" | "Url" => return Err("a URL field has no default; make it Option<rex::Url>".into()),
        other if other.chars().next().is_some_and(char::is_uppercase) && other.chars().all(char::is_alphanumeric) => {
            return Ok((other.to_string(), format!("{other}()")));
        }
        other => return Err(format!("no Swift type for the Rust type '{other}'")),
    };
    Ok((swift.into(), default.into()))
}

pub(crate) fn lower_camel(name: &str) -> String {
    let mut out = String::new();
    let mut upper = false;
    for character in name.chars() {
        if character == '_' {
            upper = true;
        } else if upper {
            out.extend(character.to_uppercase());
            upper = false;
        } else {
            out.push(character);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_rust_record_becomes_a_swift_rex_record() {
        let swift = swift_record(
            "HandPose",
            &[
                RustField { name: "hand_id", rust_type: "u8" },
                RustField { name: "pinch_strength", rust_type: "f32" },
                RustField { name: "joints", rust_type: "Vec<f32>" },
                RustField { name: "label", rust_type: "Option<String>" },
            ],
        )
        .unwrap();
        assert_eq!(
            swift,
            "// Generated by rex-codegen from the Rust declaration. Don't edit.\nimport RexCore\n\n\
             @RexRecord\nnonisolated public struct HandPose {\n  public var handId: UInt8 = 0\n  \
             public var pinchStrength: Float = 0\n  public var joints: [Float] = []\n  public var label: String? = nil\n}\n"
        );
    }

    #[test]
    fn names() {
        assert_eq!(snake("isEven"), "is_even");
        assert_eq!(snake("getURLString"), "get_url_string");
        assert_eq!(snake("type"), "r#type");
        assert_eq!(pascal("FAST"), "Fast");
        assert_eq!(pascal("the-square"), "TheSquare");
        assert_eq!(pascal("circle"), "Circle");
    }
}

/// Keeps the named modules and the records, enums and unions they reach.
fn restrict(manifest: &mut Manifest, only: &[&str]) {
    manifest.modules.retain(|module| only.contains(&module.js_name.as_str()));
    let mut reached: Vec<String> = Vec::new();
    let mut pending: Vec<Ty> = Vec::new();
    for module in &manifest.modules {
        for function in &module.functions {
            pending.extend(function.parameters.iter().map(|p| p.ty.clone()));
            pending.push(function.returns.clone());
        }
        pending.extend(module.properties.iter().map(|p| p.ty.clone()));
        pending.extend(module.events.iter().map(|e| e.payload.clone()));
    }
    while let Some(ty) = pending.pop() {
        match ty {
            Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => pending.push(*inner),
            Ty::Function { parameters, result, .. } => {
                pending.extend(parameters);
                pending.push(*result);
            }
            Ty::Record(name) if !reached.contains(&name) => {
                if let Some(record) = manifest.records.iter().find(|r| r.name == name) {
                    pending.extend(record.fields.iter().map(|f| f.ty.clone()));
                }
                reached.push(name);
            }
            Ty::Union(name) if !reached.contains(&name) => {
                if let Some(union) = manifest.unions.iter().find(|u| u.name == name) {
                    pending.extend(union.members.iter().filter_map(|(_, ty)| ty.clone()));
                }
                reached.push(name);
            }
            Ty::Enum(name) if !reached.contains(&name) => reached.push(name),
            _ => {}
        }
    }
    manifest.records.retain(|r| reached.contains(&r.name));
    manifest.enums.retain(|e| reached.contains(&e.name));
    manifest.unions.retain(|u| reached.contains(&u.name));
}
