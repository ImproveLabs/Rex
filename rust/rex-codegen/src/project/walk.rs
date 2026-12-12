use rex_decl::RustType;
use std::path::Path;

use super::Project;

/// Reads `file` and the files its `mod` items name. `owns_directory`: a crate root or `mod.rs`, whose submodules are
/// beside it; another file's are in the directory of its name.
pub(super) fn walk(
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
