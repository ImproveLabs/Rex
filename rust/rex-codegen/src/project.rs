//! A crate's declarations, read the way REX.md section 7 describes: `cargo metadata` names the library's root file,
//! the module tree is followed from it (`mod` items inline, in files, and with `#[path]`), and the path dependencies
//! that declare anything are read the same way for the types they own. Nothing is compiled. [`generate`] writes the
//! crate's `generated/` folder from them, and with `check` compares instead.

use crate::spec::{self, Callbacks, Crate};
use crate::{coded, RustTypes};
use rex_decl::codes::{PACKAGE, SHARED_PACKAGE, STALE};
use rex_decl::{Declarations, RustType, TypeRef};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

mod types;

/// One crate's declarations.
pub struct Project {
    /// The crate's directory.
    pub root: PathBuf,
    /// The crate's name as Rust spells it.
    pub name: String,
    pub declarations: Declarations,
    /// Each module's file, relative to the crate.
    pub files: BTreeMap<String, String>,
    type_files: Vec<String>,
    /// The Kotlin package of the crate's types: `[package.metadata.rex] kotlin-package`, else the first module's.
    pub kotlin_package: Option<String>,
    /// Whether `kotlin-package` is set, rather than taken from the first module.
    pub kotlin_package_declared: bool,
    /// The Rex crates this one depends on (by path).
    pub dependencies: Vec<Project>,
    dependency_imports: BTreeMap<String, Option<PathBuf>>,
    /// Output directories by language (`kotlin`, `swift`, `typescript`), from `[package.metadata.rex]`.
    pub output_dirs: BTreeMap<String, String>,
}

/// The keys `[package.metadata.rex]` may hold, each a string.
const METADATA_KEYS: &[&str] = &["kotlin-package", "kotlin-dir", "swift-dir", "typescript-dir"];

fn metadata(manifest_path: &Path) -> Result<serde_json::Value, String> {
    let place = manifest_path.display().to_string();
    let failed =
        |message: String| coded(PACKAGE, &place, message, "fix the manifest so that `cargo metadata` reads it");
    let output = std::process::Command::new(std::env::var("CARGO").unwrap_or_else(|_| "cargo".into()))
        .args(["metadata", "--no-deps", "--format-version", "1", "--offline", "--manifest-path"])
        .arg(manifest_path)
        .output()
        .map_err(|e| failed(format!("`cargo metadata` did not run: {e}")))?;
    if !output.status.success() {
        return Err(failed(format!("`cargo metadata` failed: {}", String::from_utf8_lossy(&output.stderr).trim())));
    }
    serde_json::from_slice(&output.stdout).map_err(|e| failed(format!("`cargo metadata`: {e}")))
}

/// The manifest of the workspace member `package` in the workspace of `manifest_path` (`--package`).
pub fn manifest_of(manifest_path: &Path, package: &str) -> Result<PathBuf, String> {
    let metadata = metadata(manifest_path)?;
    let members: Vec<&serde_json::Value> = metadata["workspace_members"].as_array().into_iter().flatten().collect();
    metadata["packages"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|p| members.contains(&&p["id"]))
        .find(|p| p["name"] == package)
        .and_then(|p| p["manifest_path"].as_str())
        .map(PathBuf::from)
        .ok_or_else(|| {
            coded(
                PACKAGE,
                &manifest_path.display().to_string(),
                format!("the workspace has no package `{package}`"),
                "name a workspace member, as `cargo metadata` lists it",
            )
        })
}

/// Reads the crate of `manifest_path` (a `Cargo.toml`) and the Rex crates it depends on by path.
pub fn read(manifest_path: &Path) -> Result<Project, String> {
    read_with(manifest_path, &mut Vec::new())
}

fn read_with(manifest_path: &Path, ancestors: &mut Vec<PathBuf>) -> Result<Project, String> {
    let manifest_path = manifest_path.canonicalize().map_err(|e| format!("{}: {e}", manifest_path.display()))?;
    if ancestors.contains(&manifest_path) {
        return Err(coded(
            PACKAGE,
            &manifest_path.display().to_string(),
            "cyclic Rex path dependency",
            "remove the dependency cycle",
        ));
    }
    let root_project = ancestors.is_empty();
    let metadata = metadata(&manifest_path)?;
    let package = metadata["packages"]
        .as_array()
        .and_then(|packages| {
            packages.iter().find(|p| p["manifest_path"].as_str().map(Path::new) == Some(manifest_path.as_path()))
        })
        .ok_or_else(|| {
            coded(
                PACKAGE,
                &manifest_path.display().to_string(),
                "the manifest is a workspace with no package of its own",
                "give the package with `--package <name>`, or the package's own `--manifest-path`",
            )
        })?;
    let place = format!("{} [package.metadata.rex]", manifest_path.display());
    for (key, value) in package["metadata"]["rex"].as_object().into_iter().flatten() {
        if !METADATA_KEYS.contains(&key.as_str()) {
            return Err(coded(
                PACKAGE,
                &place,
                format!("Rex has no setting `{key}`"),
                format!("the settings are {}", METADATA_KEYS.join(", ")),
            ));
        }
        if !value.is_string() {
            return Err(coded(PACKAGE, &place, format!("`{key}` is not a string"), format!("write `{key} = \"...\"`")));
        }
    }
    let root = manifest_path.parent().unwrap().to_path_buf();
    let lib = package["targets"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|t| {
            t["kind"]
                .as_array()
                .is_some_and(|k| k.iter().any(|k| k == "lib" || k == "rlib" || k == "cdylib" || k == "staticlib"))
        })
        .and_then(|t| t["src_path"].as_str());
    let mut project = Project {
        name: package["name"].as_str().unwrap_or_default().replace('-', "_"),
        root: root.clone(),
        declarations: Declarations::default(),
        files: BTreeMap::new(),
        type_files: Vec::new(),
        kotlin_package: package["metadata"]["rex"]["kotlin-package"].as_str().map(str::to_string),
        kotlin_package_declared: package["metadata"]["rex"]["kotlin-package"].is_string(),
        dependencies: Vec::new(),
        dependency_imports: BTreeMap::new(),
        output_dirs: ["kotlin", "swift", "typescript"]
            .into_iter()
            .filter_map(|l| {
                package["metadata"]["rex"][format!("{l}-dir")].as_str().map(|d| (l.to_string(), d.to_string()))
            })
            .collect(),
    };
    match lib {
        Some(lib) => walk(Path::new(lib), true, &root, &mut project, None)?,
        None if root_project => {
            return Err(coded(
                PACKAGE,
                &manifest_path.display().to_string(),
                "the package has no library target, where Rex reads declarations from",
                "declare the modules and types in the crate's `src/lib.rs`",
            ))
        }
        // A dependency with no library, or whose library is a proc-macro crate, can hold no declarations.
        None => return Ok(project),
    }
    if project.kotlin_package.is_none() {
        project.kotlin_package =
            project.declarations.modules.iter().find_map(|m| m.kotlin_package().map(str::to_string));
    }
    if root_project || !project.declarations.types.is_empty() || !project.declarations.modules.is_empty() {
        ancestors.push(manifest_path);
        let mut seen = std::collections::BTreeSet::new();
        for dependency in package["dependencies"].as_array().into_iter().flatten() {
            if !dependency["kind"].is_null() {
                continue;
            }
            let import = dependency["rename"]
                .as_str()
                .or_else(|| dependency["name"].as_str())
                .unwrap_or_default()
                .replace('-', "_");
            let Some(path) = dependency["path"].as_str() else {
                project.dependency_imports.insert(import, None);
                continue;
            };
            let path = Path::new(path);
            let path = path.canonicalize().map_err(|error| format!("{}: {error}", path.display()))?;
            project.dependency_imports.insert(import, Some(path.clone()));
            if !seen.insert(path.clone()) {
                continue;
            }
            let read = read_with(&path.join("Cargo.toml"), ancestors)?;
            if !read.declarations.types.is_empty() || !read.declarations.modules.is_empty() {
                project.dependencies.push(read);
            }
        }
        ancestors.pop();
    }
    Ok(project)
}

/// Reads `file` and the files its `mod` items name. `owns_directory`: a crate root or `mod.rs`, whose submodules are
/// beside it; another file's are in the directory of its name.
fn walk(
    file: &Path,
    owns_directory: bool,
    root: &Path,
    project: &mut Project,
    conditional: Option<(&syn::Attribute, &str)>,
) -> Result<(), String> {
    let source = std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))?;
    let relative = file.strip_prefix(root).unwrap_or(file).display().to_string();
    let parsed = syn::parse_file(&source).map_err(|e| rex_decl::Diagnostic::from(e).in_file(&relative))?;
    let directory = if owns_directory { file.parent().unwrap().to_path_buf() } else { file.with_extension("") };
    let conditional =
        conditional.or_else(|| rex_decl::conditional_attribute(&parsed.attrs).map(|attr| (attr, relative.as_str())));
    let declarations = rex_decl::read_file(&source).map_err(|e| e.in_file(&relative))?;
    for module in &declarations.modules {
        project.files.insert(module.name.clone(), relative.clone());
    }
    if let Some((attr, parent)) = conditional {
        let declaration = declarations
            .types
            .first()
            .map(RustType::name)
            .or_else(|| declarations.modules.first().map(|module| module.name.as_str()));
        if let Some(name) = declaration {
            return Err(rex_decl::conditional(attr).within(name).in_file(parent));
        }
    }
    project.type_files.extend(declarations.types.iter().map(|_| relative.clone()));
    project.declarations.extend(declarations);
    walk_items(&parsed.items, &directory, root, &relative, project, conditional)
}

fn walk_items(
    items: &[syn::Item],
    directory: &Path,
    root: &Path,
    relative: &str,
    project: &mut Project,
    conditional: Option<(&syn::Attribute, &str)>,
) -> Result<(), String> {
    for item in items {
        let syn::Item::Mod(module) = item else { continue };
        let explicit = module.attrs.iter().find(|a| a.path().is_ident("path")).and_then(|a| match &a.meta {
            syn::Meta::NameValue(nv) => match &nv.value {
                syn::Expr::Lit(syn::ExprLit { lit: syn::Lit::Str(s), .. }) => Some(s.value()),
                _ => None,
            },
            _ => None,
        });
        let name = module.ident.to_string();
        let conditional =
            conditional.or_else(|| rex_decl::conditional_attribute(&module.attrs).map(|attr| (attr, relative)));
        match &module.content {
            // Inline modules were read with their file; their `mod` files are in a directory of their name.
            Some((_, items)) => walk_items(items, &directory.join(&name), root, relative, project, conditional)?,
            None => {
                if let Some(path) = explicit {
                    walk(&directory.join(path), true, root, project, conditional)?;
                } else if directory.join(format!("{name}.rs")).exists() {
                    walk(&directory.join(format!("{name}.rs")), false, root, project, conditional)?;
                } else {
                    walk(&directory.join(&name).join("mod.rs"), true, root, project, conditional)?;
                }
            }
        }
    }
    Ok(())
}

fn shared_kotlin_package(project: &Project, what: &str, packages: &BTreeSet<String>) -> Result<String, String> {
    if project.kotlin_package_declared {
        return Ok(project.kotlin_package.clone().unwrap_or_default());
    }
    Err(coded(
        SHARED_PACKAGE,
        what,
        format!(
            "Kotlin modules of several packages use it ({})",
            packages.iter().cloned().collect::<Vec<_>>().join(", ")
        ),
        "name the package it goes to with `kotlin-package = \"...\"` in `[package.metadata.rex]`",
    ))
}

fn kotlin_type_placements(project: &Project) -> Result<BTreeMap<String, String>, String> {
    type_packages(&project.declarations)
        .into_iter()
        .map(|(name, packages)| {
            let package = match packages.len() {
                0 => project.kotlin_package.clone().unwrap_or_default(),
                1 => packages.into_iter().next().unwrap(),
                _ => shared_kotlin_package(project, &name, &packages)?,
            };
            Ok((name, package))
        })
        .collect()
}

/// The files of `generated/`, by their path inside it.
pub fn files(project: &Project) -> Result<BTreeMap<String, String>, String> {
    let projects = types::projects_in_scope(project)?;
    let layouts = projects
        .values()
        .map(|owner| kotlin_type_placements(owner).map(|packages| (owner.root.as_path(), packages)))
        .collect::<Result<BTreeMap<_, _>, _>>()?;
    types::check_type_collisions(&projects, &layouts)?;
    let selected = types::selected_dependencies(project)?;
    let dependencies: Vec<_> = selected.iter().map(|(owner, declarations)| (declarations, &layouts[owner])).collect();
    let kotlin_package = project.kotlin_package.clone().unwrap_or_default();
    let mut types = RustTypes::from_declarations(&project.declarations, &dependencies);
    check_javascript_unions(&project.declarations, &types)?;
    let unplaced = BTreeMap::new();
    let krate = Crate {
        name: &project.name,
        declarations: &project.declarations,
        files: &project.files,
        kotlin_types_package: &kotlin_package,
        dependencies: &dependencies,
        placed: &unplaced,
    };
    let header = format!("Generated by Rex from {} (src). Do not edit.", project.name);
    let mut out = BTreeMap::new();
    out.insert(".gitattributes".to_string(), "* linguist-generated=true\n".to_string());
    out.insert("rex.json".to_string(), crate::rex_json::file(&krate, &header));
    let mut callbacks = Callbacks::default();
    let mut bodies = Vec::new();
    let mut swift = project.output_dirs.contains_key("swift");
    for module in &project.declarations.modules {
        if module.kotlin_package().is_some() {
            bodies.push((module, spec::kotlin_spec(&krate, module, &mut callbacks)?));
        }
        if module.swift.is_some() {
            swift = true;
            out.insert(format!("swift/{}Spec.swift", module.name), spec::swift_spec(&krate, module));
        }
    }

    // Each type and callback goes to the package of the modules that use it; one that modules of several packages use
    // goes to `kotlin-package`, as does one no module uses.
    let mut placed = layouts[project.root.as_path()].clone();
    types.place(placed.clone());
    for (name, packages) in callbacks.uses() {
        let package = if packages.len() == 1 {
            packages.first().unwrap().clone()
        } else {
            shared_kotlin_package(project, name, packages)?
        };
        placed.insert(name.to_string(), package);
    }
    let krate = Crate { placed: &placed, ..krate };
    for (module, body) in &bodies {
        let package = module.kotlin_package().unwrap();
        out.insert(
            format!("kotlin/{}/{}Spec.kt", package.replace('.', "/"), module.name),
            spec::kotlin_spec_file(&krate, module, body)?,
        );
    }
    // Registration (REX.md 6.6): Kotlin's list per package, as Gradle may compile each package's folder on its own;
    // Swift's in one file, as a Swift target is one module.
    let mut by_package: BTreeMap<&str, Vec<&rex_decl::ModuleDecl>> = BTreeMap::new();
    for (module, _) in &bodies {
        by_package.entry(module.kotlin_package().unwrap()).or_default().push(module);
    }
    let object = spec::modules_object(&project.name);
    for (package, modules) in by_package {
        out.insert(
            format!("kotlin/{}/{object}.kt", package.replace('.', "/")),
            spec::kotlin_modules(&header, &project.name, package, &modules),
        );
    }
    let apple: Vec<&rex_decl::ModuleDecl> = project.declarations.modules.iter().filter(|m| m.swift.is_some()).collect();
    if !apple.is_empty() {
        out.insert(format!("swift/{object}.swift"), spec::swift_modules(&header, &project.name, &apple));
    }
    let callback_packages: BTreeSet<&String> = callbacks.uses().filter_map(|(name, _)| placed.get(name)).collect();
    for package in callback_packages {
        let body = callbacks.kotlin(&header, package, &[], &placed);
        let imports = spec::kotlin_imports(&krate, package, &body);
        out.insert(
            format!("kotlin/{}/Callbacks.kt", package.replace('.', "/")),
            callbacks.kotlin(&header, package, &imports, &placed),
        );
    }
    for (path, text) in crate::typescript::files(&krate, &header, &types) {
        out.insert(format!("typescript/{path}"), text);
    }
    if !project.declarations.types.is_empty() {
        let own_header = |text: String| match text.split_once('\n') {
            Some((_, rest)) => format!("// {header}\n{rest}"),
            None => text,
        };
        if !bodies.is_empty() || project.kotlin_package.is_some() {
            let packages: BTreeSet<String> =
                project.declarations.types.iter().map(|t| placed[t.name()].clone()).collect();
            for package in packages {
                out.insert(
                    format!("kotlin/{}/Types.kt", package.replace('.', "/")),
                    own_header(types.kotlin_in(&package, &kotlin_package)?),
                );
            }
        }
        if swift {
            out.insert("swift/Types.swift".to_string(), own_header(types.swift()?));
        }
    }
    Ok(out)
}

/// The names a member's type uses.
fn names(ty: &TypeRef, out: &mut Vec<String>) {
    match ty {
        TypeRef::Named(name) => out.push(name.clone()),
        TypeRef::Optional(inner) | TypeRef::List(inner) | TypeRef::Map(inner) => names(inner, out),
        TypeRef::Closure { parameters, result, .. } => {
            parameters.iter().for_each(|p| names(p, out));
            names(result, out);
        }
        _ => {}
    }
}

/// The declared types inside `name`, itself included, of this crate's declarations.
fn reached(declarations: &Declarations, name: &str, out: &mut BTreeSet<String>) {
    let Some(ty) = declarations.find(name) else { return };
    if !out.insert(name.to_string()) {
        return;
    }
    let mut inner = Vec::new();
    match ty {
        RustType::Record { fields, .. } => fields.iter().for_each(|(_, s)| s.names(&mut inner)),
        RustType::Union { cases, .. } => cases.iter().flat_map(|c| &c.values).for_each(|(_, s)| s.names(&mut inner)),
        RustType::Enum { .. } => {}
    }
    for name in inner {
        reached(declarations, &name, out);
    }
}

/// Each of the crate's types, with the Kotlin packages of the modules whose Android members reach it.
fn type_packages(declarations: &Declarations) -> BTreeMap<String, BTreeSet<String>> {
    let mut out: BTreeMap<String, BTreeSet<String>> =
        declarations.types.iter().map(|t| (t.name().to_string(), BTreeSet::new())).collect();
    for module in &declarations.modules {
        let Some(package) = module.kotlin_package() else { continue };
        let mut used = BTreeSet::new();
        for member in module.members.iter().filter(|m| m.on_android()) {
            let mut named = Vec::new();
            member.parameters.iter().for_each(|p| names(&p.ty, &mut named));
            names(&member.returns, &mut named);
            for name in named {
                reached(declarations, &name, &mut used);
            }
        }
        for name in used {
            out.entry(name).or_default().insert(package.to_string());
        }
    }
    out
}

/// REX0210: a member JavaScript calls must not reach a union JavaScript cannot tell the cases of apart.
/// The union `name` reaches (itself included) that JavaScript cannot tell the cases of apart, and why.
pub(crate) fn javascript_ambiguity_of(types: &RustTypes, name: &str) -> Option<(String, String)> {
    ambiguous(types, name, &mut Vec::new())
}

fn ambiguous(types: &RustTypes, name: &str, open: &mut Vec<String>) -> Option<(String, String)> {
    if open.iter().any(|n| n == name) {
        return None;
    }
    let ty = types.types.iter().find(|t| t.name() == name)?;
    open.push(name.to_string());
    let mut inner = Vec::new();
    let found = match ty {
        RustType::Union { cases, .. } => match types.javascript_ambiguity(cases) {
            Some(reason) => Some((name.to_string(), reason)),
            None => {
                cases.iter().flat_map(|c| &c.values).for_each(|(_, s)| s.names(&mut inner));
                None
            }
        },
        RustType::Record { fields, .. } => {
            fields.iter().for_each(|(_, s)| s.names(&mut inner));
            None
        }
        RustType::Enum { .. } => None,
    };
    let found = found.or_else(|| inner.iter().find_map(|n| ambiguous(types, n, open)));
    open.pop();
    found
}

fn check_javascript_unions(declarations: &Declarations, types: &RustTypes) -> Result<(), String> {
    for module in declarations.modules.iter().filter(|m| !m.rust_only) {
        for member in module.members.iter().filter(|m| !m.rust_only) {
            let mut named = Vec::new();
            member.parameters.iter().for_each(|p| names(&p.ty, &mut named));
            names(&member.returns, &mut named);
            if let Some((union, reason)) = named.iter().find_map(|n| javascript_ambiguity_of(types, n)) {
                return Err(coded(
                    rex_decl::codes::JAVASCRIPT_UNION,
                    &format!("{}::{}", module.name, member.name),
                    format!(
                        "it reaches the union `{union}`, which JavaScript cannot tell the cases of apart ({reason})"
                    ),
                    "mark the member `#[rex(rust_only)]`, or give the cases values JavaScript tells apart",
                ));
            }
        }
    }
    Ok(())
}

/// Where each language's files go: `generated/<language>`, or the directory `[package.metadata.rex]` names
/// (`kotlin-dir`, `swift-dir`, `typescript-dir`, relative to the crate), for a build system that needs them inside
/// its own source folders.
fn roots(project: &Project) -> Vec<(&'static str, PathBuf)> {
    ["kotlin", "swift", "typescript"]
        .into_iter()
        .map(|language| {
            let dir = project.output_dirs.get(language).map(|d| project.root.join(d));
            (language, dir.unwrap_or_else(|| project.root.join("generated").join(language)))
        })
        .collect()
}

/// The file a path of [`files`] is written to.
fn target(project: &Project, path: &str) -> PathBuf {
    for (language, root) in roots(project) {
        if let Some(rest) = path.strip_prefix(&format!("{language}/")) {
            return root.join(rest);
        }
    }
    project.root.join("generated").join(path)
}

/// Writes the crate's generated files, removing those Rex wrote before and writes no longer; with `check`, writes
/// nothing and fails naming every file that differs. Returns the files that changed (or would), relative to the crate.
pub fn generate(manifest_path: &Path, check: bool) -> Result<Vec<String>, String> {
    let project = read(manifest_path)?;
    let files = files(&project)?;
    let mut changed = Vec::new();
    // Each stale file with the declarations whose text differs in it.
    let mut stale_files = Vec::new();
    let mut written = std::collections::BTreeSet::new();
    let relative = |path: &Path| path.strip_prefix(&project.root).unwrap_or(path).display().to_string();
    for (path, text) in &files {
        let target = target(&project, path);
        written.insert(target.clone());
        let old = std::fs::read_to_string(&target).ok();
        if old.as_deref() != Some(text.as_str()) {
            changed.push(relative(&target));
            stale_files.push((relative(&target), changed_declarations(&project, old.as_deref().unwrap_or(""), text)));
            if !check {
                std::fs::create_dir_all(target.parent().unwrap()).map_err(|e| e.to_string())?;
                std::fs::write(&target, text).map_err(|e| format!("{}: {e}", target.display()))?;
            }
        }
    }
    // Only files Rex wrote are removed: an output directory may be a source folder with other files in it.
    let mut directories: Vec<PathBuf> = roots(&project).into_iter().map(|(_, root)| root).collect();
    directories.push(project.root.join("generated"));
    for directory in directories {
        for stale in existing(&directory) {
            if written.contains(&stale) || !is_generated(&stale) {
                continue;
            }
            changed.push(relative(&stale));
            let old = std::fs::read_to_string(&stale).unwrap_or_default();
            stale_files.push((relative(&stale), changed_declarations(&project, &old, "")));
            if !check {
                std::fs::remove_file(&stale).map_err(|e| e.to_string())?;
            }
        }
    }
    changed.sort();
    changed.dedup();
    if check && !changed.is_empty() {
        stale_files.sort();
        stale_files.dedup();
        let list: Vec<String> = stale_files
            .iter()
            .map(|(file, names)| match names.is_empty() {
                true => format!("\n  {file}"),
                false => format!("\n  {file} ({})", names.join(", ")),
            })
            .collect();
        return Err(coded(
            STALE,
            &project.name,
            format!("these generated files differ from what the declarations produce:{}", list.concat()),
            format!("run `rex-codegen generate --manifest-path {}` and commit the result", manifest_path.display()),
        ));
    }
    Ok(changed)
}

/// The crate's modules and types (its own and its dependencies') named on a line that is in one of `old` and `new`
/// and not the other: the declarations whose change made a file stale.
fn changed_declarations(project: &Project, old: &str, new: &str) -> Vec<String> {
    let (old_lines, new_lines): (BTreeSet<&str>, BTreeSet<&str>) = (old.lines().collect(), new.lines().collect());
    let words: BTreeSet<&str> = old_lines
        .symmetric_difference(&new_lines)
        .flat_map(|line| line.split(|c: char| !c.is_alphanumeric() && c != '_'))
        .collect();
    let projects = std::iter::once(project).chain(&project.dependencies);
    let mut names: Vec<String> = Vec::new();
    for declarations in projects.map(|p| &p.declarations) {
        let modules = declarations.modules.iter().map(|m| (m.name.as_str(), &m.members));
        for (module, members) in modules {
            let spec = format!("{module}Spec");
            if words.contains(module) || words.contains(spec.as_str()) {
                names.push(module.to_string());
            } else if let Some(member) = members.iter().find(|m| words.contains(m.js_name.as_str())) {
                names.push(format!("{module}::{}", member.name));
            }
        }
        names.extend(declarations.types.iter().map(|t| t.name()).filter(|n| words.contains(n)).map(str::to_string));
    }
    names.dedup();
    names
}

/// Whether Rex wrote `path`: its first line says so.
fn is_generated(path: &Path) -> bool {
    if path.file_name().is_some_and(|n| n == ".gitattributes") {
        return path.parent().is_some_and(|p| p.file_name().is_some_and(|n| n == "generated"));
    }
    // rex.json holds its header in its first key, on the second line.
    std::fs::read_to_string(path).is_ok_and(|text| text.lines().take(2).any(|l| l.contains("Generated by Rex from")))
}

fn existing(directory: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    let Ok(entries) = std::fs::read_dir(directory) else { return out };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            out.extend(existing(&path));
        } else {
            out.push(path);
        }
    }
    out
}
