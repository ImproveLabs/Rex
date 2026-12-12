use crate::coded;
use rex_decl::codes::STALE;
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use super::{files, read, Project};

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

/// The file a path of [`files()`] is written to.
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
