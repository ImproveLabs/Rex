use std::path::Path;
use syn::ext::IdentExt;

use super::Project;

/// Reads `file` and the files its `mod` items name. `owns_directory`: a crate root or `mod.rs`, whose submodules are
/// beside it; another file's are in the directory of its name.
pub(super) fn walk(
    file: &Path,
    owns_directory: bool,
    root: &Path,
    project: &mut Project,
    conditional: Option<(&syn::Attribute, &str)>,
    namespace: &str,
) -> Result<(), String> {
    let source = std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))?;
    let relative = file.strip_prefix(root).unwrap_or(file).display().to_string();
    let parsed = syn::parse_file(&source).map_err(|e| rexc_decl::Diagnostic::from(e).in_file(&relative))?;
    if rexc_decl::test_only(&parsed.attrs) {
        return Ok(());
    }
    let parent = file.parent().unwrap();
    let directory = if owns_directory { parent.to_path_buf() } else { file.with_extension("") };
    let conditional =
        conditional.or_else(|| rexc_decl::conditional_attribute(&parsed.attrs).map(|attr| (attr, relative.as_str())));
    let mut declarations = rexc_decl::read_source(&parsed, conditional.map(|(attr, _)| attr)).map_err(|e| {
        e.in_file(conditional.filter(|_| e.code == rexc_decl::codes::CONDITIONAL).map_or(&relative, |(_, file)| file))
    })?;
    for module in &declarations.modules {
        project.files.insert(module.name.clone(), relative.clone());
    }
    for module in declarations.rust_modules.iter().chain(&declarations.rust_objects) {
        project.files.insert(module.name.clone(), relative.clone());
    }
    for listener in &declarations.rust_listeners {
        project.files.insert(listener.name.clone(), relative.clone());
    }
    for ty in declarations.conditional_types.values_mut() {
        ty.file = Some(conditional.map_or(relative.as_str(), |(_, file)| file).to_string());
    }
    for service in &mut declarations.services {
        service.file = relative.clone();
    }
    for provider in &mut declarations.providers {
        provider.file = relative.clone();
    }
    for start in &mut declarations.starts {
        start.file = relative.clone();
    }
    for entry in &mut declarations.constants {
        entry.module.insert_str(0, namespace);
        entry.file = relative.clone();
    }
    project.type_files.extend(declarations.types.iter().map(|_| relative.clone()));
    project.declarations.extend(declarations);
    walk_items(&parsed.items, &directory, parent, root, &relative, project, conditional, namespace)
}

fn walk_items(
    items: &[syn::Item],
    directory: &Path,
    path_base: &Path,
    root: &Path,
    relative: &str,
    project: &mut Project,
    conditional: Option<(&syn::Attribute, &str)>,
    namespace: &str,
) -> Result<(), String> {
    for item in items {
        let syn::Item::Mod(module) = item else { continue };
        if rexc_decl::test_only(&module.attrs) {
            continue;
        }
        let explicit = module.attrs.iter().find(|a| a.path().is_ident("path")).and_then(|a| match &a.meta {
            syn::Meta::NameValue(nv) => match &nv.value {
                syn::Expr::Lit(syn::ExprLit { lit: syn::Lit::Str(s), .. }) => Some(s.value()),
                _ => None,
            },
            _ => None,
        });
        let name = module.ident.unraw().to_string();
        let conditional =
            conditional.or_else(|| rexc_decl::conditional_attribute(&module.attrs).map(|attr| (attr, relative)));
        let namespace = &format!("{namespace}{name}::");
        match &module.content {
            Some((_, items)) => {
                let subdirectory = explicit.map_or_else(|| directory.join(&name), |path| path_base.join(path));
                walk_items(items, &subdirectory, &subdirectory, root, relative, project, conditional, namespace)?;
            }
            None => {
                if let Some(path) = explicit {
                    walk(&path_base.join(path), true, root, project, conditional, namespace)?;
                } else {
                    let flat = directory.join(format!("{name}.rs"));
                    let nested = directory.join(&name).join("mod.rs");
                    match (flat.is_file(), nested.is_file()) {
                        (true, true) => {
                            return Err(format!(
                                "{relative}: module `{name}` has two files, `{}` and `{}`",
                                flat.display(),
                                nested.display()
                            ))
                        }
                        (true, false) => walk(&flat, false, root, project, conditional, namespace)?,
                        _ => walk(&nested, true, root, project, conditional, namespace)?,
                    }
                }
            }
        }
    }
    Ok(())
}
