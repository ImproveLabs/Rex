//! A crate's declarations, read the way REX.md section 7 describes: `cargo metadata` names the library's root file,
//! the module tree is followed from it (`mod` items inline, in files, and with `#[path]`), and the path dependencies
//! that declare anything are read the same way for the types they own. Nothing is compiled. [`generate`] writes the
//! crate's `generated/` folder from them, and with `check` compares instead.

use crate::spec::{self, Callbacks, Crate};
use crate::RustTypes;
use rex_decl::Declarations;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

/// One crate's declarations.
pub struct Project {
    /// The crate's directory.
    pub root: PathBuf,
    /// The crate's name as Rust spells it.
    pub name: String,
    pub declarations: Declarations,
    /// Each module's file, relative to the crate.
    pub files: BTreeMap<String, String>,
    /// The Kotlin package of the crate's types: `[package.metadata.rex] kotlin-package`, else the first module's.
    pub kotlin_package: Option<String>,
    /// The Rex crates this one depends on (by path).
    pub dependencies: Vec<Project>,
    /// Output directories by language (`kotlin`, `swift`, `typescript`), from `[package.metadata.rex]`.
    pub output_dirs: BTreeMap<String, String>,
}

fn metadata(manifest_path: &Path) -> Result<serde_json::Value, String> {
    let output = std::process::Command::new(std::env::var("CARGO").unwrap_or_else(|_| "cargo".into()))
        .args(["metadata", "--no-deps", "--format-version", "1", "--offline", "--manifest-path"])
        .arg(manifest_path)
        .output()
        .map_err(|e| format!("cargo metadata: {e}"))?;
    if !output.status.success() {
        return Err(format!("cargo metadata {}: {}", manifest_path.display(), String::from_utf8_lossy(&output.stderr)));
    }
    serde_json::from_slice(&output.stdout).map_err(|e| format!("cargo metadata: {e}"))
}

/// Reads the crate of `manifest_path` (a `Cargo.toml`) and the Rex crates it depends on by path.
pub fn read(manifest_path: &Path) -> Result<Project, String> {
    read_with(manifest_path, true)
}

fn read_with(manifest_path: &Path, dependencies: bool) -> Result<Project, String> {
    let manifest_path = manifest_path.canonicalize().map_err(|e| format!("{}: {e}", manifest_path.display()))?;
    let metadata = metadata(&manifest_path)?;
    let package = metadata["packages"]
        .as_array()
        .and_then(|packages| {
            packages.iter().find(|p| p["manifest_path"].as_str().map(Path::new) == Some(manifest_path.as_path()))
        })
        .ok_or_else(|| format!("{}: no package", manifest_path.display()))?;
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
        .and_then(|t| t["src_path"].as_str())
        .ok_or_else(|| format!("{}: no library target", manifest_path.display()))?;
    let mut project = Project {
        name: package["name"].as_str().unwrap_or_default().replace('-', "_"),
        root: root.clone(),
        declarations: Declarations::default(),
        files: BTreeMap::new(),
        kotlin_package: package["metadata"]["rex"]["kotlin-package"].as_str().map(str::to_string),
        dependencies: Vec::new(),
        output_dirs: ["kotlin", "swift", "typescript"]
            .into_iter()
            .filter_map(|l| {
                package["metadata"]["rex"][format!("{l}-dir")].as_str().map(|d| (l.to_string(), d.to_string()))
            })
            .collect(),
    };
    walk(Path::new(lib), true, &root, &mut project)?;
    if project.kotlin_package.is_none() {
        project.kotlin_package =
            project.declarations.modules.iter().find_map(|m| m.kotlin_package().map(str::to_string));
    }
    if dependencies {
        for dependency in package["dependencies"].as_array().into_iter().flatten() {
            let Some(path) = dependency["path"].as_str() else { continue };
            let read = read_with(&Path::new(path).join("Cargo.toml"), false)?;
            if !read.declarations.types.is_empty() || !read.declarations.modules.is_empty() {
                project.dependencies.push(read);
            }
        }
    }
    Ok(project)
}

/// Reads `file` and the files its `mod` items name. `owns_directory`: a crate root or `mod.rs`, whose submodules are
/// beside it; another file's are in the directory of its name.
fn walk(file: &Path, owns_directory: bool, root: &Path, project: &mut Project) -> Result<(), String> {
    let source = std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))?;
    let relative = file.strip_prefix(root).unwrap_or(file).display().to_string();
    let parsed = syn::parse_file(&source).map_err(|e| rex_decl::Diagnostic::from(e).in_file(&relative))?;
    let directory = if owns_directory { file.parent().unwrap().to_path_buf() } else { file.with_extension("") };
    let declarations = rex_decl::read_file(&source).map_err(|e| e.in_file(&relative))?;
    for module in &declarations.modules {
        project.files.insert(module.name.clone(), relative.clone());
    }
    project.declarations.extend(declarations);
    walk_items(&parsed.items, &directory, root, project)
}

fn walk_items(items: &[syn::Item], directory: &Path, root: &Path, project: &mut Project) -> Result<(), String> {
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
        match &module.content {
            // Inline modules were read with their file; their `mod` files are in a directory of their name.
            Some((_, items)) => walk_items(items, &directory.join(&name), root, project)?,
            None => {
                if let Some(path) = explicit {
                    walk(&directory.join(path), true, root, project)?;
                } else if directory.join(format!("{name}.rs")).exists() {
                    walk(&directory.join(format!("{name}.rs")), false, root, project)?;
                } else {
                    walk(&directory.join(&name).join("mod.rs"), true, root, project)?;
                }
            }
        }
    }
    Ok(())
}

/// The files of `generated/`, by their path inside it.
pub fn files(project: &Project) -> Result<BTreeMap<String, String>, String> {
    let dependencies: Vec<(&Declarations, &str)> = project
        .dependencies
        .iter()
        .map(|d| (&d.declarations, d.kotlin_package.as_deref().unwrap_or_default()))
        .collect();
    let kotlin_package = project.kotlin_package.clone().unwrap_or_default();
    let krate = Crate {
        name: &project.name,
        declarations: &project.declarations,
        files: &project.files,
        kotlin_types_package: &kotlin_package,
        dependencies: &dependencies,
    };
    let header = format!("Generated by Rex from {} (src). Do not edit.", project.name);
    let mut out = BTreeMap::new();
    out.insert(".gitattributes".to_string(), "* linguist-generated=true\n".to_string());
    let mut callbacks: BTreeMap<String, Callbacks> = BTreeMap::new();
    let mut kotlin = false;
    let mut swift = false;
    for module in &project.declarations.modules {
        if let Some(package) = module.kotlin_package() {
            kotlin = true;
            let text = spec::kotlin_spec(&krate, module, callbacks.entry(package.to_string()).or_default())?;
            out.insert(format!("kotlin/{}/{}Spec.kt", package.replace('.', "/"), module.name), text);
        }
        if module.swift.is_some() {
            swift = true;
            out.insert(format!("swift/{}Spec.swift", module.name), spec::swift_spec(&krate, module));
        }
    }
    for (package, callbacks) in &callbacks {
        if callbacks.is_empty() {
            continue;
        }
        let body = callbacks.kotlin(&header, package, &[]);
        let imports = spec::kotlin_imports(&krate, package, &body);
        out.insert(
            format!("kotlin/{}/Callbacks.kt", package.replace('.', "/")),
            callbacks.kotlin(&header, package, &imports),
        );
    }
    if !project.declarations.types.is_empty() {
        let types = RustTypes::from_declarations(&project.declarations, &dependencies)?;
        let own_header = |text: String| match text.split_once('\n') {
            Some((_, rest)) => format!("// {header}\n{rest}"),
            None => text,
        };
        if kotlin || project.kotlin_package.is_some() {
            out.insert(
                format!("kotlin/{}/Types.kt", kotlin_package.replace('.', "/")),
                own_header(types.kotlin(&kotlin_package)?),
            );
        }
        if swift {
            out.insert("swift/Types.swift".to_string(), own_header(types.swift()?));
        }
    }
    Ok(out)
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
    let mut written = std::collections::BTreeSet::new();
    let relative = |path: &Path| path.strip_prefix(&project.root).unwrap_or(path).display().to_string();
    for (path, text) in &files {
        let target = target(&project, path);
        written.insert(target.clone());
        if std::fs::read_to_string(&target).ok().as_deref() != Some(text.as_str()) {
            changed.push(relative(&target));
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
            if !check {
                std::fs::remove_file(&stale).map_err(|e| e.to_string())?;
            }
        }
    }
    changed.sort();
    changed.dedup();
    if check && !changed.is_empty() {
        return Err(format!(
            "generated files are stale: {}. Run `rex-codegen generate --manifest-path {}`",
            changed.join(", "),
            manifest_path.display()
        ));
    }
    Ok(changed)
}

/// Whether Rex wrote `path`: its first line says so.
fn is_generated(path: &Path) -> bool {
    if path.file_name().is_some_and(|n| n == ".gitattributes") {
        return path.parent().is_some_and(|p| p.file_name().is_some_and(|n| n == "generated"));
    }
    std::fs::read_to_string(path)
        .is_ok_and(|text| text.lines().next().is_some_and(|l| l.contains("Generated by Rex from")))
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
