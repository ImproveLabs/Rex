//! Types that Rust declares and Swift or Kotlin use: a crate's records, enums and unions, written once in Rust, become
//! the Swift a module uses (`@RexRecord` structs, `RexEnum` enums, `@RexUnion` enums), the Kotlin (`@Record` classes,
//! `Enumerable` enums, `@Union` sealed interfaces) and the Rust codec impls of the same declarations, so the sides
//! read and write the same bytes. The module bindings then use the Rust types as
//! declared ([`crate::Options::rust_types`]) instead of declaring their own.
//!
//! What a declaration may be: a `pub struct` with named fields (a record), a `pub enum` whose variants carry nothing
//! (an enum, crossing by its Swift case name), or a `pub enum` whose variants carry values (a union: a variant with no
//! value is a tag, `V(T)` or `V { x: T }` carries one value, `V { x: T, y: U }` carries its fields as the record `V`).
//! Field types: `bool`, `i8`…`i64`, `u8`…`u64`, `f32`, `f64`, `String`, `Vec<u8>` (Swift `Data`), `Vec<T>`,
//! `Option<T>`, `HashMap<String, T>`, `rex::Url`, `rex::Date` and the other declared types. Anything else is an
//! error naming the type and the field.

use crate::model::{Enum, Field, Manifest, Platform, Record, Ty, Union};
use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write;
use syn::{Fields, GenericArgument, Item, PathArguments, Type, Visibility};

/// A type that Rust declares, as Swift and the codec see it.
#[derive(Debug, Clone)]
pub enum RustType {
    Record { name: String, fields: Vec<(String, Shape)> },
    Enum { name: String, cases: Vec<String> },
    Union { name: String, cases: Vec<UnionCase> },
}

/// A union variant: its Rust name, how it is written (`V`, `V(T)` or `V { x: T }`), and its values.
#[derive(Debug, Clone)]
pub struct UnionCase {
    pub name: String,
    pub style: CaseStyle,
    pub values: Vec<(String, Shape)>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CaseStyle {
    Unit,
    Tuple,
    Named,
}

/// A field type, by what crosses.
#[derive(Debug, Clone, PartialEq)]
pub enum Shape {
    Scalar(&'static str),
    String,
    Data,
    Url,
    Date,
    Optional(Box<Shape>),
    Array(Box<Shape>),
    Dictionary(Box<Shape>),
    Named(String),
}

impl RustType {
    pub fn name(&self) -> &str {
        match self {
            RustType::Record { name, .. } | RustType::Enum { name, .. } | RustType::Union { name, .. } => name,
        }
    }
}

/// One file of Rust-declared types, for [`RustTypes::parse_files`].
pub struct TypesFile<'a> {
    /// What errors call the file, such as its path on disk.
    pub name: &'a str,
    /// The module path that reaches its types in the declaring crate (`crate::geometry`).
    pub path: &'a str,
    pub source: &'a str,
}

/// The types a Rust source file declares, in order, or those of several files ([`RustTypes::parse_files`]).
pub struct RustTypes {
    pub types: Vec<RustType>,
    /// The module path that reaches each type, when the types come from several files; `None` for the types of one
    /// file, which the caller places ([`crate::Declared::path`], [`RustTypes::rust_impls`]).
    paths: Vec<Option<String>>,
    /// The doc comments of the declarations, by [`RustTypes::doc`]'s keys.
    docs: BTreeMap<String, String>,
    /// For each type another crate owns ([`RustTypes::parse_files_using`]), the Kotlin package that crate writes it in:
    /// this crate uses it but writes no Swift, Kotlin or codec for it.
    elsewhere: Vec<Option<String>>,
}

impl RustTypes {
    /// The doc comment Rust gives a declaration: `Type`, `Type.field`, `Type::Case` (an enum or union case), or
    /// `Type::Case.field` (`value` for a tuple case's one value).
    pub fn doc(&self, key: &str) -> Option<&str> {
        self.docs.get(key).map(String::as_str)
    }

    /// Reads every `pub struct` and `pub enum` of a Rust source file (a file of shared types).
    pub fn parse(source: &str) -> Result<RustTypes, String> {
        let (types, docs) = Self::read(source)?;
        let parsed = RustTypes { paths: vec![None; types.len()], elsewhere: vec![None; types.len()], types, docs };
        parsed.check_names()?;
        parsed.check_swift_names()?;
        Ok(parsed)
    }

    /// Reads several files of shared types as one set, each with the module path that reaches its types: a type may use
    /// one another file declares, and generation imports each type from its own file's path. Two declarations of one
    /// name, in one file or two, are an error naming both files.
    pub fn parse_files(files: &[TypesFile<'_>]) -> Result<RustTypes, String> {
        let mut types = Vec::new();
        let mut paths = Vec::new();
        // A doc comment's key starts with its type's name, which no two files share.
        let mut docs = BTreeMap::new();
        let mut declared: BTreeMap<String, &TypesFile<'_>> = BTreeMap::new();
        for file in files {
            let (read, file_docs) = Self::read(file.source).map_err(|e| format!("{}: {e}", file.name))?;
            docs.extend(file_docs);
            for ty in read {
                let mut names = vec![ty.name().to_string()];
                if let RustType::Union { cases, .. } = &ty {
                    names.extend(cases.iter().filter(|c| c.values.len() > 1).map(|c| c.name.clone()));
                }
                for name in names {
                    let Some(first) = declared.insert(name.clone(), file) else { continue };
                    return Err(if first.name == file.name {
                        format!("{}: two declarations name {name} (a union case with two or more values is a record of the case's name)", file.name)
                    } else {
                        format!(
                            "{name} is declared in {} ({}) and in {} ({}): Swift, Kotlin and the bindings need one type per name, so rename one (a union case with two or more values is a record of the case's name)",
                            first.name, first.path, file.name, file.path
                        )
                    });
                }
                types.push(ty);
                paths.push(Some(file.path.to_string()));
            }
        }
        let parsed = RustTypes { elsewhere: vec![None; types.len()], types, paths, docs };
        let name = |e: String| if let [file] = files { format!("{}: {e}", file.name) } else { e };
        parsed.check_names().map_err(name)?;
        parsed.check_swift_names().map_err(name)?;
        Ok(parsed)
    }

    /// [`RustTypes::parse_files`] for this crate's files (`own`) and files of types another crate owns (`used`, each
    /// with the module path that reaches its types from this crate, `shared::types`, and the Kotlin package the owning
    /// crate writes them in). This crate's types may use those, and its modules may take them; the bindings import
    /// them from their path. Swift, Kotlin and codec impls are written for `own` only: the owning crate writes them for
    /// the others, once, however many crates use them. Two declarations of one name are an error, own or used.
    pub fn parse_files_using(own: &[TypesFile<'_>], used: &[(TypesFile<'_>, &str)]) -> Result<RustTypes, String> {
        let files: Vec<TypesFile<'_>> = own
            .iter()
            .chain(used.iter().map(|(file, _)| file))
            .map(|file| TypesFile { name: file.name, path: file.path, source: file.source })
            .collect();
        let mut parsed = RustTypes::parse_files(&files)?;
        // `parse_files` keeps each file's types together, in the order of the files.
        let mut index = 0;
        for (file, package) in own.iter().map(|f| (f, None)).chain(used.iter().map(|(f, p)| (f, Some(*p)))) {
            let count = Self::read(file.source).map(|(types, _)| types.len()).unwrap_or(0);
            for slot in &mut parsed.elsewhere[index..index + count] {
                *slot = package.map(str::to_string);
            }
            index += count;
        }
        Ok(parsed)
    }

    /// Whether this crate writes `ty`'s Swift, Kotlin and codec: not when another crate owns it.
    fn writes(&self, ty: &RustType) -> bool {
        let index = self.types.iter().position(|t| t.name() == ty.name()).expect("a declared type");
        self.elsewhere[index].is_none()
    }

    /// The module path that reaches a declared type, when the types come from several files.
    pub fn path_of(&self, name: &str) -> Option<&str> {
        let index = self.types.iter().position(|t| t.name() == name)?;
        self.paths.get(index)?.as_deref()
    }

    /// The `pub struct` and `pub enum` declarations of one source file, unchecked, and their doc comments.
    fn read(source: &str) -> Result<(Vec<RustType>, BTreeMap<String, String>), String> {
        let file = syn::parse_file(source).map_err(|e| format!("not Rust: {e}"))?;
        let mut types = Vec::new();
        for item in &file.items {
            match item {
                Item::Struct(item) if matches!(item.vis, Visibility::Public(_)) => {
                    let name = item.ident.to_string();
                    no_generics(&name, &item.generics)?;
                    let Fields::Named(fields) = &item.fields else {
                        return Err(format!("the struct {name} has no named fields: a record needs them"));
                    };
                    let fields = fields
                        .named
                        .iter()
                        .map(|field| {
                            let field_name = field.ident.as_ref().unwrap().to_string();
                            shape(&field.ty)
                                .map(|s| (field_name.clone(), s))
                                .map_err(|e| format!("{name}.{field_name}: {e}"))
                        })
                        .collect::<Result<_, _>>()?;
                    types.push(RustType::Record { name, fields });
                }
                Item::Enum(item) if matches!(item.vis, Visibility::Public(_)) => {
                    let name = item.ident.to_string();
                    no_generics(&name, &item.generics)?;
                    if item.variants.iter().all(|v| matches!(v.fields, Fields::Unit)) {
                        if let Some(v) = item.variants.iter().find(|v| v.discriminant.is_some()) {
                            return Err(format!(
                                "{name}::{}: an enum crosses by its case name, not a discriminant",
                                v.ident
                            ));
                        }
                        types.push(RustType::Enum {
                            name,
                            cases: item.variants.iter().map(|v| v.ident.to_string()).collect(),
                        });
                        continue;
                    }
                    let mut cases = Vec::new();
                    for variant in &item.variants {
                        let case = variant.ident.to_string();
                        let (style, values) = match &variant.fields {
                            Fields::Unit => (CaseStyle::Unit, Vec::new()),
                            Fields::Unnamed(fields) if fields.unnamed.len() == 1 => {
                                let s = shape(&fields.unnamed[0].ty).map_err(|e| format!("{name}::{case}: {e}"))?;
                                (CaseStyle::Tuple, vec![("value".to_string(), s)])
                            }
                            Fields::Unnamed(_) => {
                                return Err(format!(
                                    "{name}::{case} carries several unnamed values: name them (`{case} {{ x: T, y: U }}`) or carry one record"
                                ))
                            }
                            Fields::Named(fields) => {
                                let values = fields
                                    .named
                                    .iter()
                                    .map(|field| {
                                        let field_name = field.ident.as_ref().unwrap().to_string();
                                        shape(&field.ty)
                                            .map(|s| (field_name.clone(), s))
                                            .map_err(|e| format!("{name}::{case}.{field_name}: {e}"))
                                    })
                                    .collect::<Result<Vec<_>, _>>()?;
                                (CaseStyle::Named, values)
                            }
                        };
                        cases.push(UnionCase { name: case, style, values });
                    }
                    types.push(RustType::Union { name, cases });
                }
                _ => {}
            }
        }
        Ok((types, docs_of(&file)))
    }

    /// Every name the declarations put in a manifest: the types, and the record of each union case with two or more
    /// values (named after the case). The module bindings use these as declared.
    pub fn names(&self) -> Vec<String> {
        let mut names = Vec::new();
        for ty in &self.types {
            names.push(ty.name().to_string());
            if let RustType::Union { cases, .. } = ty {
                names.extend(cases.iter().filter(|c| c.values.len() > 1).map(|c| c.name.clone()));
            }
        }
        names
    }

    fn check_names(&self) -> Result<(), String> {
        let mut seen = BTreeMap::new();
        for name in self.names() {
            if seen.insert(name.clone(), ()).is_some() {
                return Err(format!(
                    "two declarations name {name} (a union case with two or more values is a record of the case's name)"
                ));
            }
        }
        for ty in &self.types {
            let mut named = Vec::new();
            match ty {
                RustType::Record { fields, .. } => fields.iter().for_each(|(_, s)| s.names(&mut named)),
                RustType::Union { cases, .. } => {
                    cases.iter().flat_map(|c| &c.values).for_each(|(_, s)| s.names(&mut named))
                }
                RustType::Enum { .. } => {}
            }
            for name in named {
                if !self.types.iter().any(|t| t.name() == name) {
                    let these = if self.paths.iter().flatten().collect::<BTreeSet<_>>().len() > 1 {
                        "none of the files declares"
                    } else {
                        "this file doesn't declare"
                    };
                    return Err(format!("{} uses {name}, which {these}", ty.name()));
                }
            }
        }
        Ok(())
    }

    /// Swift names that would need backticks, which the manifest would then carry: rename them in Rust.
    fn check_swift_names(&self) -> Result<(), String> {
        let check = |what: String, swift: String| {
            if SWIFT_KEYWORDS.contains(&swift.as_str()) {
                Err(format!("{what} is `{swift}` in Swift, a keyword: rename it"))
            } else {
                Ok(())
            }
        };
        for ty in &self.types {
            match ty {
                RustType::Record { name, fields } => {
                    for (field, _) in fields {
                        check(format!("{name}.{field}"), lower_camel(field))?;
                    }
                }
                RustType::Enum { name, cases } => {
                    for case in cases {
                        check(format!("{name}::{case}"), lower_camel_ident(case))?;
                    }
                }
                RustType::Union { name, cases } => {
                    for case in cases {
                        check(format!("{name}::{}", case.name), lower_camel_ident(&case.name))?;
                        if case.style == CaseStyle::Named {
                            for (field, _) in &case.values {
                                check(format!("{name}::{}.{field}", case.name), lower_camel(field))?;
                            }
                        }
                    }
                }
            }
        }
        Ok(())
    }

    /// The declarations as the Apple manifest of their Swift describes them, to compare with the manifest the Swift
    /// module's scan wrote.
    pub(crate) fn manifest(&self) -> Manifest {
        let mut manifest =
            Manifest { platform: Platform::Apple, modules: vec![], records: vec![], enums: vec![], unions: vec![] };
        for ty in &self.types {
            match ty {
                RustType::Record { name, fields } => manifest.records.push(Record {
                    name: name.clone(),
                    file: None,
                    fields: fields
                        .iter()
                        .map(|(field, shape)| Field {
                            name: lower_camel(field),
                            ty: self.ty(shape),
                            optional_on_wire: false,
                        })
                        .collect(),
                }),
                RustType::Enum { name, cases } => manifest.enums.push(Enum {
                    name: name.clone(),
                    raw: Ty::String,
                    cases: cases.iter().map(|c| (lower_camel_ident(c), lower_camel_ident(c))).collect(),
                }),
                RustType::Union { name, cases } => {
                    let mut members = Vec::new();
                    for case in cases {
                        let swift_case = lower_camel_ident(&case.name);
                        let ty = match case.values.len() {
                            0 => None,
                            1 => Some(self.ty(&case.values[0].1)),
                            _ => {
                                manifest.records.push(Record {
                                    name: case.name.clone(),
                                    file: None,
                                    fields: case
                                        .values
                                        .iter()
                                        .map(|(field, shape)| Field {
                                            name: lower_camel(field),
                                            ty: self.ty(shape),
                                            optional_on_wire: false,
                                        })
                                        .collect(),
                                });
                                Some(Ty::Record(case.name.clone()))
                            }
                        };
                        members.push((swift_case, ty));
                    }
                    manifest.unions.push(Union { name: name.clone(), members });
                }
            }
        }
        manifest
    }

    /// The declarations as `platform`'s manifest describes them: on Android, where Kotlin has no unsigned integers,
    /// a `u8` or `u16` is the `Int` and a `u32` the `Long` that the generated Kotlin holds it in.
    pub(crate) fn manifest_on(&self, platform: Platform) -> Manifest {
        let mut manifest = self.manifest();
        if platform == Platform::Android {
            fn widen(ty: &mut Ty) {
                match ty {
                    Ty::U8 | Ty::U16 => *ty = Ty::I32,
                    Ty::U32 => *ty = Ty::I64,
                    Ty::Optional(inner) | Ty::List(inner) | Ty::Map(inner) => widen(inner),
                    _ => {}
                }
            }
            manifest.records.iter_mut().flat_map(|r| &mut r.fields).for_each(|f| widen(&mut f.ty));
            manifest.unions.iter_mut().flat_map(|u| &mut u.members).filter_map(|(_, ty)| ty.as_mut()).for_each(widen);
        }
        manifest
    }

    /// The manifest type of a field shape.
    pub(crate) fn ty(&self, shape: &Shape) -> Ty {
        match shape {
            Shape::Scalar(rust) => match *rust {
                "bool" => Ty::Bool,
                "i8" => Ty::I8,
                "i16" => Ty::I16,
                "i32" => Ty::I32,
                "i64" => Ty::I64,
                "u8" => Ty::U8,
                "u16" => Ty::U16,
                "u32" => Ty::U32,
                "u64" => Ty::U64,
                "f32" => Ty::F32,
                _ => Ty::F64,
            },
            Shape::String => Ty::String,
            Shape::Data => Ty::Bytes,
            Shape::Url => Ty::Url,
            Shape::Date => Ty::Date,
            Shape::Optional(inner) => Ty::Optional(Box::new(self.ty(inner))),
            Shape::Array(inner) => Ty::List(Box::new(self.ty(inner))),
            Shape::Dictionary(inner) => Ty::Map(Box::new(self.ty(inner))),
            Shape::Named(name) => self.named(name),
        }
    }

    /// The manifest type of a declared name.
    pub(crate) fn named(&self, name: &str) -> Ty {
        match self.find(name) {
            Some(RustType::Enum { .. }) => Ty::Enum(name.into()),
            Some(RustType::Union { .. }) => Ty::Union(name.into()),
            _ => Ty::Record(name.into()),
        }
    }

    fn find(&self, name: &str) -> Option<&RustType> {
        self.types.iter().find(|t| t.name() == name)
    }

    /// The Swift declarations, one file.
    pub fn swift(&self) -> Result<String, String> {
        let mut out = String::from(
            "// Generated by rex-codegen from the Rust declarations. Don't edit.\nimport Foundation\nimport RexCore\n#if REX_NODE\nimport RexNodeAPI\n#endif\n",
        );
        for ty in self.types.iter().filter(|t| self.writes(t)) {
            out.push('\n');
            match ty {
                RustType::Record { name, fields } => {
                    out.push_str(&swift_doc(self.doc(name), ""));
                    writeln!(out, "@RexRecord\nnonisolated public struct {name} {{").unwrap();
                    for (field, shape) in fields {
                        out.push_str(&swift_doc(self.doc(&format!("{name}.{field}")), "  "));
                        writeln!(
                            out,
                            "  public var {}: {} = {}",
                            lower_camel(field),
                            self.swift_type(shape),
                            self.default(shape, 0)?
                        )
                        .unwrap();
                    }
                    writeln!(out, "}}").unwrap();
                }
                RustType::Enum { name, cases } => {
                    out.push_str(&swift_doc(self.doc(name), ""));
                    writeln!(out, "nonisolated public enum {name}: String, Sendable, RexEnum {{").unwrap();
                    for case in cases {
                        out.push_str(&swift_doc(self.doc(&format!("{name}::{case}")), "  "));
                        writeln!(out, "  case {}", lower_camel_ident(case)).unwrap();
                    }
                    writeln!(out, "}}").unwrap();
                }
                RustType::Union { name, cases } => {
                    out.push_str(&swift_doc(self.doc(name), ""));
                    writeln!(out, "@RexUnion\nnonisolated public enum {name} {{").unwrap();
                    for case in cases {
                        let swift_case = lower_camel_ident(&case.name);
                        out.push_str(&swift_doc(self.union_case_doc(name, case).as_deref(), "  "));
                        match case.style {
                            CaseStyle::Unit => writeln!(out, "  case {swift_case}").unwrap(),
                            CaseStyle::Tuple => {
                                writeln!(out, "  case {swift_case}({})", self.swift_type(&case.values[0].1)).unwrap()
                            }
                            CaseStyle::Named => {
                                let values: Vec<String> = case
                                    .values
                                    .iter()
                                    .map(|(field, shape)| format!("{}: {}", lower_camel(field), self.swift_type(shape)))
                                    .collect();
                                writeln!(out, "  case {swift_case}({})", values.join(", ")).unwrap()
                            }
                        }
                    }
                    writeln!(out, "}}").unwrap();
                }
            }
        }
        Ok(out)
    }

    /// A union case's doc comment for Swift: the case's, then a `- name: doc` line per documented value (`value` for a
    /// tuple case's one value), which Swift shows as the associated value's.
    fn union_case_doc(&self, union: &str, case: &UnionCase) -> Option<String> {
        let mut doc = self.doc(&format!("{union}::{}", case.name)).map(str::to_string);
        for (field, _) in &case.values {
            let Some(value_doc) = self.doc(&format!("{union}::{}.{field}", case.name)) else { continue };
            let label = if case.style == CaseStyle::Tuple { "value".to_string() } else { lower_camel(field) };
            let line = format!("- {label}: {}", value_doc.replace('\n', " "));
            doc = Some(match doc {
                Some(doc) => format!("{doc}\n\n{line}"),
                None => line,
            });
        }
        doc
    }

    fn swift_type(&self, shape: &Shape) -> String {
        match shape {
            Shape::Scalar(rust) => swift_scalar(rust).to_string(),
            Shape::String => "String".into(),
            Shape::Data => "Data".into(),
            Shape::Url => "URL".into(),
            Shape::Date => "Date".into(),
            Shape::Optional(inner) => format!("{}?", self.swift_type(inner)),
            Shape::Array(inner) => format!("[{}]", self.swift_type(inner)),
            Shape::Dictionary(inner) => format!("[String: {}]", self.swift_type(inner)),
            Shape::Named(name) => name.clone(),
        }
    }

    /// A Swift default for a record field, which Expo's `@Record` needs for `init()`.
    fn default(&self, shape: &Shape, depth: usize) -> Result<String, String> {
        if depth > 16 {
            return Err("a record field's type contains itself with no optional between: it has no default".into());
        }
        Ok(match shape {
            Shape::Scalar("bool") => "false".into(),
            Shape::Scalar(_) => "0".into(),
            Shape::String => "\"\"".into(),
            Shape::Data => "Data()".into(),
            Shape::Url => "URL(fileURLWithPath: \"/\")".into(),
            Shape::Date => "Date(timeIntervalSince1970: 0)".into(),
            Shape::Optional(_) => "nil".into(),
            Shape::Array(_) => "[]".into(),
            Shape::Dictionary(_) => "[:]".into(),
            Shape::Named(name) => match self.find(name) {
                Some(RustType::Record { .. }) => format!("{name}()"),
                Some(RustType::Enum { cases, .. }) => format!(".{}", lower_camel_ident(&cases[0])),
                Some(RustType::Union { cases, .. }) => {
                    let case = &cases[0];
                    let swift_case = lower_camel_ident(&case.name);
                    match case.style {
                        CaseStyle::Unit => format!(".{swift_case}"),
                        CaseStyle::Tuple => format!(".{swift_case}({})", self.default(&case.values[0].1, depth + 1)?),
                        CaseStyle::Named => {
                            let values = case
                                .values
                                .iter()
                                .map(|(field, shape)| {
                                    Ok(format!("{}: {}", lower_camel(field), self.default(shape, depth + 1)?))
                                })
                                .collect::<Result<Vec<_>, String>>()?;
                            format!(".{swift_case}({})", values.join(", "))
                        }
                    }
                }
                None => return Err(format!("{name} is not declared")),
            },
        })
    }

    /// The Kotlin declarations, one file in `package`: `@Record` data classes, `Enumerable` enums crossing by the same
    /// raw names as Swift's cases, and `@Union` sealed interfaces (a tag is a `@Tag` object, one value a value class, two
    /// or more a `@Record` class named after the case). Kotlin has no unsigned integers, URL or date that cross to
    /// Rust: those are errors naming the field. A union JavaScript can't tell the cases of apart (see
    /// [`RustTypes::javascript_ambiguity`]) is a Rex `@RexUnion` instead, which only Kotlin and Rust pass.
    pub fn kotlin(&self, package: &str) -> Result<String, String> {
        self.check_kotlin_names()?;
        let mut body = String::new();
        let (mut record, mut enumerable, mut union, mut tag, mut rex_union) = (false, false, false, false, false);
        for ty in self.types.iter().filter(|t| self.writes(t)) {
            body.push('\n');
            match ty {
                RustType::Record { name, fields } => {
                    if fields.is_empty() {
                        return Err(format!("{name} has no fields: a Kotlin record needs one"));
                    }
                    record = true;
                    let fields = self.kotlin_fields(fields, name).map_err(|e| format!("{name}.{e}"))?;
                    body.push_str(&kdoc(self.doc(name), ""));
                    writeln!(body, "@Record\ndata class {name}(\n{fields})").unwrap();
                }
                RustType::Enum { name, cases } => {
                    enumerable = true;
                    body.push_str(&kdoc(self.doc(name), ""));
                    writeln!(body, "enum class {name}(val value: String) : Enumerable {{").unwrap();
                    for case in cases {
                        body.push_str(&kdoc(self.doc(&format!("{name}::{case}")), "  "));
                        writeln!(body, "  {}({:?}),", screaming_snake(case), lower_camel_ident(case)).unwrap();
                    }
                    writeln!(body, "}}").unwrap();
                }
                RustType::Union { name, cases } => {
                    let ambiguity = self.javascript_ambiguity(cases);
                    if let Some(reason) = &ambiguity {
                        rex_union = true;
                        writeln!(body, "// JavaScript can't pass it: {reason}. Not an error: Kotlin and Rust pass a @RexUnion; mark the members that use it @RustOnly, or give the cases values JavaScript tells apart to make it an @Union.").unwrap();
                    } else {
                        union = true;
                    }
                    body.push_str(&kdoc(self.doc(name), ""));
                    body.push_str(if ambiguity.is_some() { "@RexUnion\n" } else { "@Union\n" });
                    writeln!(body, "sealed interface {name} {{").unwrap();
                    for case in cases {
                        let variant = &case.name;
                        let case_doc = self.doc(&format!("{name}::{variant}"));
                        match case.values.as_slice() {
                            [] => {
                                tag = true;
                                body.push_str(&kdoc(case_doc, "  "));
                                writeln!(
                                    body,
                                    "  @Tag({:?})\n  data object {variant} : {name}\n",
                                    lower_camel_ident(variant)
                                )
                                .unwrap();
                            }
                            [(field, shape)] => {
                                let value =
                                    if case.style == CaseStyle::Tuple { "value".into() } else { lower_camel(field) };
                                let ty = self.kotlin_type(shape).map_err(|e| format!("{name}::{variant}: {e}"))?;
                                let value_doc = self
                                    .doc(&format!("{name}::{variant}.{field}"))
                                    .map(|doc| format!("@property {value} {doc}"));
                                let doc = match (case_doc, value_doc) {
                                    (Some(case), Some(value)) => Some(format!("{case}\n\n{value}")),
                                    (case, value) => case.map(str::to_string).or(value),
                                };
                                body.push_str(&kdoc(doc.as_deref(), "  "));
                                writeln!(body, "  @JvmInline\n  value class {variant}(val {value}: {ty}) : {name}\n")
                                    .unwrap();
                            }
                            values => {
                                record = true;
                                let fields = self
                                    .kotlin_fields(values, &format!("{name}::{variant}"))
                                    .map_err(|e| format!("{name}::{variant}.{e}"))?
                                    .lines()
                                    .map(|line| format!("  {line}\n"))
                                    .collect::<String>();
                                body.push_str(&kdoc(case_doc, "  "));
                                writeln!(body, "  @Record\n  data class {variant}(\n{fields}  ) : {name}\n").unwrap();
                            }
                        }
                    }
                    // The blank line after the last case.
                    body.pop();
                    writeln!(body, "}}").unwrap();
                }
            }
        }
        let mut out = format!(
            "// Generated by rex-codegen from the Rust declarations. Don't edit: change them and generate again.\npackage {package}\n\n"
        );
        for (used, import) in [(enumerable, "Enumerable"), (record, "Record"), (tag, "Tag"), (union, "Union")] {
            if used {
                writeln!(out, "import io.github.expo.modules.v2.{import}").unwrap();
            }
        }
        if rex_union {
            writeln!(out, "import dev.improve.rex.RexUnion").unwrap();
        }
        // The types another crate owns that these use, from the package it writes them in.
        let mut used = BTreeSet::new();
        for ty in self.types.iter().filter(|t| self.writes(t)) {
            let mut named = Vec::new();
            match ty {
                RustType::Record { fields, .. } => fields.iter().for_each(|(_, s)| s.names(&mut named)),
                RustType::Union { cases, .. } => {
                    cases.iter().flat_map(|c| &c.values).for_each(|(_, s)| s.names(&mut named))
                }
                RustType::Enum { .. } => {}
            }
            for name in named {
                let index = self.types.iter().position(|t| t.name() == name).expect("checked when parsed");
                if let Some(owner) = self.elsewhere[index].as_deref().filter(|owner| *owner != package) {
                    used.insert(format!("{owner}.{name}"));
                }
            }
        }
        for import in used {
            writeln!(out, "import {import}").unwrap();
        }
        out.push_str(&body);
        Ok(out)
    }

    /// A record's fields as Kotlin constructor properties, one per line.
    fn kotlin_fields(&self, fields: &[(String, Shape)], owner: &str) -> Result<String, String> {
        let mut out = String::new();
        for (field, shape) in fields {
            let doc = self.doc(&format!("{owner}.{field}"));
            let doc = match (doc, unsigned_range(shape)) {
                (doc, None) => doc.map(str::to_owned),
                (None, Some(range)) => Some(range),
                (Some(doc), Some(range)) => Some(format!("{doc}\n\n{range}")),
            };
            out.push_str(&kdoc(doc.as_deref(), "  "));
            let ty = self.kotlin_type(shape).map_err(|e| format!("{field}: {e}"))?;
            writeln!(out, "  val {}: {ty},", lower_camel(field)).unwrap();
        }
        Ok(out)
    }

    fn kotlin_type(&self, shape: &Shape) -> Result<String, String> {
        Ok(match shape {
            Shape::Scalar(rust) => match *rust {
                "bool" => "Boolean",
                "i8" => "Byte",
                "i16" => "Short",
                "i32" => "Int",
                "i64" => "Long",
                "f32" => "Float",
                "f64" => "Double",
                // Kotlin's unsigned integers don't cross: the signed type that holds every value does, and Rust's
                // codec refuses a value outside the range (`ERR_REX_DECODE`).
                "u8" | "u16" => "Int",
                "u32" => "Long",
                unsigned => {
                    return Err(format!(
                        "`{unsigned}` has no Kotlin form: Kotlin's widest integer that crosses is Long (i64). Use i64, \
                         or a String for values past i64::MAX"
                    ))
                }
            }
            .into(),
            Shape::String => "String".into(),
            Shape::Data => "ByteArray".into(),
            Shape::Url | Shape::Date => {
                return Err("rex::Url and rex::Date have no Kotlin form: use a String or an i64".into())
            }
            Shape::Optional(inner) if matches!(**inner, Shape::Optional(_)) => {
                return Err("an optional of an optional has no Kotlin form".into())
            }
            Shape::Optional(inner) => format!("{}?", self.kotlin_type(inner)?),
            Shape::Array(inner) => format!("List<{}>", self.kotlin_type(inner)?),
            Shape::Dictionary(inner) => format!("Map<String, {}>", self.kotlin_type(inner)?),
            Shape::Named(name) => name.clone(),
        })
    }

    /// Why JavaScript can't tell the cases of a union apart, or `None` when it may: then Kotlin declares it an
    /// `@Union`, which JavaScript passes too, and otherwise a `@RexUnion`. A JavaScript value goes to the first case
    /// that takes it, so Expo's `@Union` rejects a case an earlier one takes every value of, and a case whose single
    /// value is optional. This finds only cases it is sure of, all of which the compiler plugin rejects, so a union
    /// that compiled as an `@Union` stays one.
    pub fn javascript_ambiguity<'a>(&'a self, cases: &'a [UnionCase]) -> Option<String> {
        #[derive(PartialEq)]
        enum Kind<'a> {
            Tag,
            Boolean,
            Number(&'a str),
            Text,
            Enum,
            Binary,
            Array,
            Map,
            Record(Vec<&'a str>),
            Other,
        }
        let required = |fields: &'a [(String, Shape)]| -> Vec<&'a str> {
            fields.iter().filter(|(_, s)| !matches!(s, Shape::Optional(_))).map(|(f, _)| f.as_str()).collect()
        };
        let kind = |case: &'a UnionCase| -> Kind<'a> {
            match case.values.as_slice() {
                [] => Kind::Tag,
                [(_, shape)] => match shape {
                    Shape::Scalar("bool") => Kind::Boolean,
                    Shape::Scalar(n @ ("i32" | "i64" | "f32" | "f64")) => Kind::Number(n),
                    Shape::String => Kind::Text,
                    Shape::Data => Kind::Binary,
                    Shape::Array(_) => Kind::Array,
                    Shape::Dictionary(_) => Kind::Map,
                    Shape::Named(name) => match self.types.iter().find(|t| t.name() == name) {
                        Some(RustType::Record { fields, .. }) => Kind::Record(required(fields)),
                        Some(RustType::Enum { .. }) => Kind::Enum,
                        _ => Kind::Other,
                    },
                    _ => Kind::Other,
                },
                values => Kind::Record(required(values)),
            }
        };
        if let Some(case) = cases.iter().find(|c| matches!(c.values.as_slice(), [(_, Shape::Optional(_))])) {
            return Some(format!("{}'s single value is optional, and JavaScript's null would pick no case", case.name));
        }
        for case in cases {
            if let [(_, Shape::Named(name))] = case.values.as_slice() {
                if let Some(RustType::Union { .. }) = self.types.iter().find(|t| t.name() == name) {
                    return Some(format!(
                        "{} holds the union {name}, and JavaScript can't pick a case inside a case",
                        case.name
                    ));
                }
            }
        }
        for (at, later) in cases.iter().enumerate() {
            for earlier in &cases[..at] {
                let (mine, theirs) = (kind(earlier), kind(later));
                let same_value = match (earlier.values.as_slice(), later.values.as_slice()) {
                    ([(_, a)], [(_, b)]) => a == b,
                    _ => false,
                };
                let shadows = same_value
                    || match (&mine, &theirs) {
                        (Kind::Boolean, Kind::Boolean) => true,
                        (Kind::Number("f32" | "f64"), Kind::Number(_)) => true,
                        (Kind::Number("i64"), Kind::Number("i32" | "i64")) => true,
                        (Kind::Number("i32"), Kind::Number("i32")) => true,
                        (Kind::Text, Kind::Text | Kind::Tag | Kind::Enum) => true,
                        (Kind::Map, Kind::Record(_)) => true,
                        (Kind::Record(mine), Kind::Record(theirs)) => mine.iter().all(|f| theirs.contains(f)),
                        _ => false,
                    };
                if shadows {
                    return Some(format!("{} takes every value {} would", earlier.name, later.name));
                }
            }
        }
        None
    }

    /// Kotlin names that would need backticks: rename them in Rust.
    fn check_kotlin_names(&self) -> Result<(), String> {
        let check = |what: String, kotlin: String| {
            if KOTLIN_KEYWORDS.contains(&kotlin.as_str()) {
                Err(format!("{what} is `{kotlin}` in Kotlin, a keyword: rename it"))
            } else {
                Ok(())
            }
        };
        for ty in &self.types {
            match ty {
                RustType::Record { name, fields } => {
                    for (field, _) in fields {
                        check(format!("{name}.{field}"), lower_camel(field))?;
                    }
                }
                RustType::Enum { .. } => {}
                RustType::Union { name, cases } => {
                    for case in cases.iter().filter(|c| c.style == CaseStyle::Named) {
                        for (field, _) in &case.values {
                            check(format!("{name}::{}.{field}", case.name), lower_camel(field))?;
                        }
                    }
                }
            }
        }
        Ok(())
    }

    /// The Rust codec impls of the declarations (`rex::Encode`, `rex::Decode`), for a file in the declaring crate that
    /// reaches the types at `path` (`crate::types`), or for types read from several files, at each file's own path.
    pub fn rust_impls(&self, path: &str) -> String {
        let mut out = String::from("// Generated by rex-codegen from the Rust declarations. Don't edit.\n");
        writeln!(out, "#![cfg_attr(rustfmt, rustfmt::skip)]\n#![allow(clippy::all, unused_imports)]").unwrap();
        let mut imported = Vec::new();
        for each in self.paths.iter().map(|p| p.as_deref().unwrap_or(path)).chain(self.paths.is_empty().then_some(path))
        {
            if !imported.contains(&each) {
                imported.push(each);
                writeln!(out, "use {each}::*;").unwrap();
            }
        }
        for ty in self.types.iter().filter(|t| self.writes(t)) {
            match ty {
                RustType::Record { name, fields } => {
                    let encode: String =
                        fields.iter().map(|(f, _)| format!("        rex::Encode::encode(&self.{f}, out);\n")).collect();
                    let decode: String = fields
                        .iter()
                        .map(|(f, _)| format!("            {f}: rex::Decode::decode(input)?,\n"))
                        .collect();
                    writeln!(
                        out,
                        "\nimpl rex::Encode for {name} {{\n    fn encode(&self, out: &mut rex::Writer) {{\n{encode}    }}\n}}\n\nimpl rex::Decode for {name} {{\n    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {{\n        Ok({name} {{\n{decode}        }})\n    }}\n}}"
                    )
                    .unwrap();
                }
                RustType::Enum { name, cases } => {
                    let encode: String = cases
                        .iter()
                        .map(|c| format!("            {name}::{c} => {:?},\n", lower_camel_ident(c)))
                        .collect();
                    let decode: String = cases
                        .iter()
                        .map(|c| format!("            {:?} => Ok({name}::{c}),\n", lower_camel_ident(c)))
                        .collect();
                    writeln!(
                        out,
                        "\nimpl rex::Encode for {name} {{\n    fn encode(&self, out: &mut rex::Writer) {{\n        let raw: &str = match self {{\n{encode}        }};\n        rex::Encode::encode(&raw, out);\n    }}\n}}\n\nimpl rex::Decode for {name} {{\n    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {{\n        let raw = <String as rex::Decode>::decode(input)?;\n        match raw.as_str() {{\n{decode}            other => Err(rex::Error::new(\"ERR_REX_DECODE\", format!(\"{{other:?}} is not a {name}\"))),\n        }}\n    }}\n}}"
                    )
                    .unwrap();
                }
                RustType::Union { name, cases } => {
                    let mut encode = String::new();
                    let mut decode = String::new();
                    for (index, case) in cases.iter().enumerate() {
                        let variant = &case.name;
                        match case.style {
                            CaseStyle::Unit => {
                                writeln!(encode, "            {name}::{variant} => out.put_i32({index}),").unwrap();
                                writeln!(decode, "            {index} => Ok({name}::{variant}),").unwrap();
                            }
                            CaseStyle::Tuple => {
                                writeln!(encode, "            {name}::{variant}(value) => {{\n                out.put_i32({index});\n                rex::Encode::encode(value, out);\n            }}").unwrap();
                                writeln!(
                                    decode,
                                    "            {index} => Ok({name}::{variant}(rex::Decode::decode(input)?)),"
                                )
                                .unwrap();
                            }
                            CaseStyle::Named => {
                                let names: Vec<&str> = case.values.iter().map(|(f, _)| f.as_str()).collect();
                                let writes: String = names
                                    .iter()
                                    .map(|f| format!("                rex::Encode::encode({f}, out);\n"))
                                    .collect();
                                writeln!(encode, "            {name}::{variant} {{ {} }} => {{\n                out.put_i32({index});\n{writes}            }}", names.join(", ")).unwrap();
                                let reads: Vec<String> =
                                    names.iter().map(|f| format!("{f}: rex::Decode::decode(input)?")).collect();
                                writeln!(
                                    decode,
                                    "            {index} => Ok({name}::{variant} {{ {} }}),",
                                    reads.join(", ")
                                )
                                .unwrap();
                            }
                        }
                    }
                    writeln!(
                        out,
                        "\nimpl rex::Encode for {name} {{\n    fn encode(&self, out: &mut rex::Writer) {{\n        match self {{\n{encode}        }}\n    }}\n}}\n\nimpl rex::Decode for {name} {{\n    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {{\n        match <i32 as rex::Decode>::decode(input)? {{\n{decode}            other => Err(rex::Error::new(\"ERR_REX_DECODE\", format!(\"{{other}} is not a {name} case\"))),\n        }}\n    }}\n}}"
                    )
                    .unwrap();
                }
            }
        }
        out
    }
}

impl Shape {
    fn names(&self, out: &mut Vec<String>) {
        match self {
            Shape::Named(name) => out.push(name.clone()),
            Shape::Optional(inner) | Shape::Array(inner) | Shape::Dictionary(inner) => inner.names(out),
            _ => {}
        }
    }
}

fn no_generics(name: &str, generics: &syn::Generics) -> Result<(), String> {
    if generics.params.is_empty() {
        Ok(())
    } else {
        Err(format!("{name} is generic: a shared type is the same in every build, so it can't be"))
    }
}

/// The shape of a Rust field type.
fn shape(ty: &Type) -> Result<Shape, String> {
    let Type::Path(path) = ty else {
        return Err(format!("the type `{}` has no Swift form", quote_type(ty)));
    };
    let segments: Vec<String> = path.path.segments.iter().map(|s| s.ident.to_string()).collect();
    let last = path.path.segments.last().unwrap();
    let argument = |index: usize| -> Result<&Type, String> {
        let PathArguments::AngleBracketed(arguments) = &last.arguments else {
            return Err(format!("`{}` needs its type arguments", quote_type(ty)));
        };
        match arguments.args.iter().filter(|a| matches!(a, GenericArgument::Type(_))).nth(index) {
            Some(GenericArgument::Type(inner)) => Ok(inner),
            _ => Err(format!("`{}` needs its type arguments", quote_type(ty))),
        }
    };
    let last_name = last.ident.to_string();
    let rex_path = segments.len() == 2 && segments[0] == "rex";
    Ok(match last_name.as_str() {
        "bool" | "i8" | "i16" | "i32" | "i64" | "u8" | "u16" | "u32" | "u64" | "f32" | "f64" if segments.len() == 1 => {
            Shape::Scalar(match last_name.as_str() {
                "bool" => "bool",
                "i8" => "i8",
                "i16" => "i16",
                "i32" => "i32",
                "i64" => "i64",
                "u8" => "u8",
                "u16" => "u16",
                "u32" => "u32",
                "u64" => "u64",
                "f32" => "f32",
                _ => "f64",
            })
        }
        "String" => Shape::String,
        "Url" if rex_path => Shape::Url,
        "Date" if rex_path => Shape::Date,
        "Option" => Shape::Optional(Box::new(shape(argument(0)?)?)),
        "Vec" => match shape(argument(0)?)? {
            Shape::Scalar("u8") => Shape::Data,
            element => Shape::Array(Box::new(element)),
        },
        "HashMap" => {
            if shape(argument(0)?)? != Shape::String {
                return Err(format!("`{}`: a dictionary's keys are strings", quote_type(ty)));
            }
            Shape::Dictionary(Box::new(shape(argument(1)?)?))
        }
        "usize" | "isize" | "char" | "i128" | "u128" => {
            return Err(format!("`{last_name}` has no Swift form: use a fixed-width integer or a String"))
        }
        _ if segments.len() == 1 && matches!(last.arguments, PathArguments::None) => Shape::Named(last_name),
        _ => return Err(format!("the type `{}` has no Swift form", quote_type(ty))),
    })
}

/// Kotlin's hard keywords, which a property can't be named without backticks.
const KOTLIN_KEYWORDS: &[&str] = &[
    "as",
    "break",
    "class",
    "continue",
    "do",
    "else",
    "false",
    "for",
    "fun",
    "if",
    "in",
    "interface",
    "is",
    "null",
    "object",
    "package",
    "return",
    "super",
    "this",
    "throw",
    "true",
    "try",
    "typealias",
    "typeof",
    "val",
    "var",
    "when",
    "while",
];

/// A Rust variant (`OpenConnection`) as a Kotlin enum entry (`OPEN_CONNECTION`).
fn screaming_snake(name: &str) -> String {
    let mut out = String::new();
    for (index, character) in name.chars().enumerate() {
        if character.is_uppercase() && index > 0 {
            out.push('_');
        }
        out.extend(character.to_uppercase());
    }
    out
}

const SWIFT_KEYWORDS: &[&str] = &[
    "associatedtype",
    "class",
    "deinit",
    "enum",
    "extension",
    "fileprivate",
    "func",
    "import",
    "init",
    "inout",
    "internal",
    "let",
    "open",
    "operator",
    "private",
    "protocol",
    "public",
    "rethrows",
    "static",
    "struct",
    "subscript",
    "typealias",
    "var",
    "break",
    "case",
    "continue",
    "default",
    "defer",
    "do",
    "else",
    "fallthrough",
    "for",
    "guard",
    "if",
    "in",
    "repeat",
    "return",
    "switch",
    "where",
    "while",
    "as",
    "catch",
    "false",
    "is",
    "nil",
    "super",
    "self",
    "Self",
    "throw",
    "throws",
    "true",
    "try",
    "Any",
    "some",
    "any",
];

fn quote_type(ty: &Type) -> String {
    use quote::ToTokens;
    ty.to_token_stream().to_string()
}

fn swift_scalar(rust: &str) -> &'static str {
    match rust {
        "bool" => "Bool",
        "i8" => "Int8",
        "i16" => "Int16",
        "i32" => "Int32",
        "i64" => "Int",
        "u8" => "UInt8",
        "u16" => "UInt16",
        "u32" => "UInt32",
        "u64" => "UInt",
        "f32" => "Float",
        _ => "Double",
    }
}

/// `pinch_strength` -> `pinchStrength`.
fn lower_camel(name: &str) -> String {
    crate::lower_camel(name)
}

/// A Rust variant (`OnBattery`) as a Swift case (`onBattery`).
fn lower_camel_ident(name: &str) -> String {
    let mut chars = name.chars();
    match chars.next() {
        Some(first) => first.to_lowercase().chain(chars).collect(),
        None => String::new(),
    }
}

/// The doc comments (`///`) of a file's public declarations, keyed as [`RustTypes::doc`] reads them.
fn docs_of(file: &syn::File) -> BTreeMap<String, String> {
    let mut docs = BTreeMap::new();
    let mut add = |key: String, attrs: &[syn::Attribute]| {
        if let Some(doc) = doc_text(attrs) {
            docs.insert(key, doc);
        }
    };
    fn fields(owner: &str, fields: &Fields, add: &mut dyn FnMut(String, &[syn::Attribute])) {
        match fields {
            Fields::Named(named) => {
                for field in &named.named {
                    add(format!("{owner}.{}", field.ident.as_ref().unwrap()), &field.attrs);
                }
            }
            Fields::Unnamed(unnamed) => {
                for field in &unnamed.unnamed {
                    add(format!("{owner}.value"), &field.attrs);
                }
            }
            Fields::Unit => {}
        }
    }
    for item in &file.items {
        match item {
            Item::Struct(item) if matches!(item.vis, Visibility::Public(_)) => {
                let name = item.ident.to_string();
                add(name.clone(), &item.attrs);
                fields(&name, &item.fields, &mut add);
            }
            Item::Enum(item) if matches!(item.vis, Visibility::Public(_)) => {
                let name = item.ident.to_string();
                add(name.clone(), &item.attrs);
                for variant in &item.variants {
                    let case = format!("{name}::{}", variant.ident);
                    add(case.clone(), &variant.attrs);
                    fields(&case, &variant.fields, &mut add);
                }
            }
            _ => {}
        }
    }
    docs
}

/// The text of `///` comments (`#[doc = "..."]`), one line each with the space after `///` dropped.
fn doc_text(attrs: &[syn::Attribute]) -> Option<String> {
    let lines: Vec<String> = attrs
        .iter()
        .filter(|attr| attr.path().is_ident("doc"))
        .filter_map(|attr| match &attr.meta {
            syn::Meta::NameValue(syn::MetaNameValue {
                value: syn::Expr::Lit(syn::ExprLit { lit: syn::Lit::Str(text), .. }),
                ..
            }) => Some(text.value()),
            _ => None,
        })
        .flat_map(|text| {
            text.split('\n')
                .map(|line| line.strip_prefix(' ').unwrap_or(line).trim_end().to_string())
                .collect::<Vec<_>>()
        })
        .collect();
    let text = lines.join("\n").trim_matches('\n').to_string();
    (!text.is_empty()).then_some(text)
}

/// A Swift doc comment (`///`) of `doc` at `indent`, ending in a newline; nothing without one.
fn swift_doc(doc: Option<&str>, indent: &str) -> String {
    let Some(doc) = doc else { return String::new() };
    doc.lines()
        .map(|line| if line.is_empty() { format!("{indent}///\n") } else { format!("{indent}/// {line}\n") })
        .collect()
}

/// What a Kotlin field of a Rust unsigned integer may hold (the integer alone, or in an optional, list or map), for
/// its KDoc; `None` for any other field.
fn unsigned_range(shape: &Shape) -> Option<String> {
    let (rust, max) = match shape {
        Shape::Scalar("u8") => ("u8", "255"),
        Shape::Scalar("u16") => ("u16", "65535"),
        Shape::Scalar("u32") => ("u32", "4294967295"),
        Shape::Optional(inner) | Shape::Array(inner) | Shape::Dictionary(inner) => return unsigned_range(inner),
        _ => return None,
    };
    Some(format!("A `{rust}` in Rust: 0 to {max}. Rust refuses another value (`ERR_REX_DECODE`)."))
}

/// A KDoc comment of `doc` at `indent`, ending in a newline; nothing without one.
fn kdoc(doc: Option<&str>, indent: &str) -> String {
    let Some(doc) = doc else { return String::new() };
    // `*/` would end the comment early.
    let doc = doc.replace("*/", "*&#47;");
    if !doc.contains('\n') {
        return format!("{indent}/** {doc} */\n");
    }
    let mut out = format!("{indent}/**\n");
    for line in doc.lines() {
        if line.is_empty() {
            out.push_str(&format!("{indent} *\n"));
        } else {
            out.push_str(&format!("{indent} * {line}\n"));
        }
    }
    out.push_str(&format!("{indent} */\n"));
    out
}
