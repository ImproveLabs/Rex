use super::walk::walk;
use crate::coded;
use crate::native_files::Native;
use rexc_decl::codes::PACKAGE;
use rexc_decl::Declarations;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::rc::Rc;

/// One crate's declarations.
pub struct Project {
    /// The crate's directory.
    pub root: PathBuf,
    /// The crate's name as Rust spells it.
    pub name: String,
    pub declarations: Declarations,
    /// Each module's file, relative to the crate.
    pub files: BTreeMap<String, String>,
    pub(super) type_files: Vec<String>,
    /// The Kotlin package of the crate's types: `[package.metadata.rexc] kotlin-package`, else the first module's.
    pub kotlin_package: Option<String>,
    /// Whether `kotlin-package` is set, rather than taken from the first module.
    pub kotlin_package_declared: bool,
    /// The Rexc crates this one depends on (by path).
    pub dependencies: Vec<Project>,
    pub(super) dependency_imports: BTreeMap<String, Option<PathBuf>>,
    /// Output directories by language (`kotlin`, `swift`, `typescript`), from `[package.metadata.rexc]` or
    /// `[workspace.metadata.rexc]`.
    pub output_dirs: BTreeMap<String, String>,
    /// The template of the TypeScript files' names (`typescript-file`, [`crate::typescript::file_names`]).
    pub typescript_file: String,
    /// The template of the Kotlin files' names (`kotlin-file`, [`crate::native_files`]).
    pub kotlin_file: String,
    /// The template of the Swift files' names (`swift-file`).
    pub swift_file: String,
}

impl Project {
    /// The template of `native`'s files' names.
    pub(super) fn template(&self, native: Native) -> &str {
        match native {
            Native::Kotlin => &self.kotlin_file,
            Native::Swift => &self.swift_file,
        }
    }

    /// Where `language`'s files go: `generated/android/kotlin`, `generated/ios/swift` and `generated/typescript`
    /// (Nitro Modules' `<platform>/<language>` layout), or the directory `[package.metadata.rexc]` names. A native
    /// directory with no `generated` component gets a `generated/` subdirectory, unless its file template is not the
    /// default: the files are marked by name then, and sit beside hand-written ones.
    pub(super) fn output_root(&self, language: &str) -> PathBuf {
        let Some(directory) = self.output_dirs.get(language) else {
            let place = match language {
                "kotlin" => "android/kotlin",
                "swift" => "ios/swift",
                other => other,
            };
            return self.root.join("generated").join(place);
        };
        let directory = self.root.join(directory);
        match self.appended_generated(language) {
            "" => directory,
            subdirectory => directory.join(subdirectory),
        }
    }

    /// Whether a configured native directory gets a `generated/` subdirectory.
    fn appended_generated(&self, language: &str) -> &'static str {
        let Some(native) = Native::of(language) else { return "" };
        let configured = self.output_dirs.get(language).map(Path::new);
        let has = configured.is_some_and(|d| d.components().any(|part| part.as_os_str() == "generated"));
        if has || self.template(native) != native.default_template() {
            ""
        } else {
            "generated"
        }
    }

    /// Whether Rexc owns the directory `language`'s files go in: its own `generated/` folder, so that it may delete
    /// any file it wrote there. A native directory that holds hand-written files too (a file template that is not the
    /// default, in a directory with no `generated` component) is not.
    pub(super) fn owns(&self, language: &str) -> bool {
        let Some(native) = Native::of(language) else {
            return language != "typescript" || !self.output_dirs.contains_key(language);
        };
        match self.output_dirs.get(language) {
            None => true,
            Some(directory) => {
                Path::new(directory).components().any(|part| part.as_os_str() == "generated")
                    || self.template(native) == native.default_template()
            }
        }
    }

    fn has_declarations(&self) -> bool {
        !self.declarations.types.is_empty()
            || !self.declarations.modules.is_empty()
            || !self.declarations.rust_modules.is_empty()
            || !self.declarations.rust_objects.is_empty()
            || !self.declarations.rust_listeners.is_empty()
            || !self.declarations.error_codes.is_empty()
            || !self.declarations.conditional_types.is_empty()
            || !self.declarations.services.is_empty()
            || !self.declarations.providers.is_empty()
            || !self.declarations.starts.is_empty()
            || self.declarations.constants.iter().any(|c| !c.export.languages.is_empty())
    }
}

/// The keys `[package.metadata.rexc]` may hold, each a string.
const METADATA_KEYS: &[&str] =
    &["kotlin-package", "kotlin-dir", "kotlin-file", "swift-dir", "swift-file", "typescript-dir", "typescript-file"];

/// The keys `[workspace.metadata.rexc]` may hold: defaults for every crate of the workspace, which a crate's own
/// `[package.metadata.rexc]` overrides. Directories stay relative to each crate.
const WORKSPACE_KEYS: &[&str] =
    &["kotlin-dir", "kotlin-file", "swift-dir", "swift-file", "typescript-dir", "typescript-file"];

fn check_settings(settings: &serde_json::Value, keys: &[&str], place: &str) -> Result<(), String> {
    for (key, value) in settings.as_object().into_iter().flatten() {
        if !keys.contains(&key.as_str()) {
            return Err(coded(
                PACKAGE,
                place,
                format!("Rexc has no setting `{key}` here"),
                format!("the settings are {}", keys.join(", ")),
            ));
        }
        if !value.is_string() {
            return Err(coded(PACKAGE, place, format!("`{key}` is not a string"), format!("write `{key} = \"...\"`")));
        }
    }
    Ok(())
}

thread_local! {
    /// `cargo metadata` by manifest, for every package each run listed, once [`share_metadata()`] is called.
    static METADATA: std::cell::RefCell<Option<BTreeMap<PathBuf, Rc<serde_json::Value>>>> = Default::default();
}

/// Keeps each `cargo metadata` run for the rest of the process, for every crate it lists. `--no-deps` lists every
/// member of the workspace, so one run then serves all the crates of a workspace the process reads. Only for a
/// process in which no manifest changes, such as one run of the `rexc-codegen` command.
pub fn share_metadata() {
    METADATA.with_borrow_mut(|cache| {
        cache.get_or_insert_default();
    });
}

fn metadata(manifest_path: &Path) -> Result<Rc<serde_json::Value>, String> {
    let manifest_path = &manifest_path.canonicalize().unwrap_or_else(|_| manifest_path.to_path_buf());
    if let Some(metadata) = METADATA.with_borrow(|cache| cache.as_ref()?.get(manifest_path).cloned()) {
        return Ok(metadata);
    }
    let place = manifest_path.display().to_string();
    let failed =
        |message: String| coded(PACKAGE, &place, message, "fix the manifest so that `cargo metadata` reads it");
    let mut command = std::process::Command::new(std::env::var("CARGO").unwrap_or_else(|_| "cargo".into()));
    command.args(["metadata", "--no-deps", "--format-version", "1", "--offline", "--manifest-path"]).arg(manifest_path);
    // Cargo reads the crate's workspace and its `[patch]` from where it runs.
    if let Some(directory) = manifest_path.parent().filter(|d| !d.as_os_str().is_empty()) {
        command.current_dir(directory);
    }
    let output = command.output().map_err(|e| failed(format!("`cargo metadata` did not run: {e}")))?;
    if !output.status.success() {
        return Err(failed(format!("`cargo metadata` failed: {}", String::from_utf8_lossy(&output.stderr).trim())));
    }
    let metadata: Rc<serde_json::Value> =
        Rc::new(serde_json::from_slice(&output.stdout).map_err(|e| failed(format!("`cargo metadata`: {e}")))?);
    METADATA.with_borrow_mut(|cache| {
        let Some(cache) = cache else { return };
        for package in metadata["packages"].as_array().into_iter().flatten() {
            if let Some(path) = package["manifest_path"].as_str() {
                cache.insert(PathBuf::from(path), metadata.clone());
            }
        }
        cache.insert(manifest_path.clone(), metadata.clone());
    });
    Ok(metadata)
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

/// Reads the crate of `manifest_path` (a `Cargo.toml`) and the Rexc crates it depends on by path.
pub fn read(manifest_path: &Path) -> Result<Project, String> {
    read_with(manifest_path, &mut Vec::new(), true)
}

/// Like [`read()`], but `None` for a crate with no library or nothing declared in it, which has no generated files:
/// for crates found in a Cargo workspace rather than named (`rexc generate --all`).
pub fn read_declared(manifest_path: &Path) -> Result<Option<Project>, String> {
    let project = read_with(manifest_path, &mut Vec::new(), false)?;
    Ok(project.has_declarations().then_some(project))
}

/// `root_project` is a crate generated for: it must have a library, and its path dependencies are read even when it
/// declares nothing itself.
fn read_with(manifest_path: &Path, ancestors: &mut Vec<PathBuf>, root_project: bool) -> Result<Project, String> {
    let manifest_path = manifest_path.canonicalize().map_err(|e| format!("{}: {e}", manifest_path.display()))?;
    if ancestors.contains(&manifest_path) {
        return Err(coded(
            PACKAGE,
            &manifest_path.display().to_string(),
            "cyclic Rexc path dependency",
            "remove the dependency cycle",
        ));
    }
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
    let place = format!("{} [package.metadata.rexc]", manifest_path.display());
    let own = &package["metadata"]["rexc"];
    check_settings(own, METADATA_KEYS, &place)?;
    let workspace = &metadata["metadata"]["rexc"];
    let workspace_place = match metadata["workspace_root"].as_str() {
        Some(root) => format!("{}/Cargo.toml [workspace.metadata.rexc]", root),
        None => "[workspace.metadata.rexc]".to_string(),
    };
    check_settings(workspace, WORKSPACE_KEYS, &workspace_place)?;
    let setting = |key: &str| own[key].as_str().or_else(|| workspace[key].as_str());
    let typescript_file = setting("typescript-file").unwrap_or(crate::typescript::file_names::DEFAULT);
    let typescript_file_place = if own["typescript-file"].is_string() { &place } else { &workspace_place };
    crate::typescript::file_names::check(typescript_file, typescript_file_place)?;
    let native_file = |native: Native| -> Result<String, String> {
        let template = setting(native.key()).unwrap_or(native.default_template());
        let template_place = if own[native.key()].is_string() { &place } else { &workspace_place };
        crate::native_files::check(native, template, template_place)?;
        Ok(template.to_string())
    };
    let kotlin_file = native_file(Native::Kotlin)?;
    let swift_file = native_file(Native::Swift)?;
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
        kotlin_package: package["metadata"]["rexc"]["kotlin-package"].as_str().map(str::to_string),
        kotlin_package_declared: package["metadata"]["rexc"]["kotlin-package"].is_string(),
        dependencies: Vec::new(),
        dependency_imports: BTreeMap::new(),
        output_dirs: ["kotlin", "swift", "typescript"]
            .into_iter()
            .filter_map(|l| setting(&format!("{l}-dir")).map(|d| (l.to_string(), d.to_string())))
            .collect(),
        typescript_file: typescript_file.to_string(),
        kotlin_file,
        swift_file,
    };
    match lib {
        Some(lib) => walk(Path::new(lib), true, &root, &mut project, None, "")?,
        None if root_project => {
            return Err(coded(
                PACKAGE,
                &manifest_path.display().to_string(),
                "the package has no library target, where Rexc reads declarations from",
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
    if root_project || project.has_declarations() {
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
            let read = read_with(&path.join("Cargo.toml"), ancestors, false)?;
            if read.has_declarations() {
                project.dependencies.push(read);
            }
        }
        ancestors.pop();
    }
    Ok(project)
}
