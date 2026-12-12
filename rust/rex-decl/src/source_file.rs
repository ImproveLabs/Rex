use crate::{
    conditional, conditional_attribute, conditional_contains, docs_of, read_args, read_module, read_types,
    Declarations, Result, RustType, TypeImports,
};

/// Whether a trait is a module declaration: it carries `#[rex::module]` (or `#[module]`, imported).
fn module_attribute(item: &syn::ItemTrait) -> Option<&syn::Attribute> {
    item.attrs.iter().find(|attr| is_module_attribute(&attr.meta))
}

fn is_module_attribute(meta: &syn::Meta) -> bool {
    let segments: Vec<String> = meta.path().segments.iter().map(|s| s.ident.to_string()).collect();
    segments == ["rex", "module"] || segments == ["module"]
}

/// Reads one source file's declarations, and those of its inline `mod` blocks.
pub fn read_file(source: &str) -> Result<Declarations> {
    let file = syn::parse_file(source)?;
    let mut out = Declarations::default();
    read_items(&file.items, &mut out)?;
    if let Some(attr) = conditional_attribute(&file.attrs) {
        let name =
            out.types.first().map(RustType::name).or_else(|| out.modules.first().map(|module| module.name.as_str()));
        if let Some(name) = name {
            return Err(conditional(attr).within(name));
        }
    }
    Ok(out)
}

fn type_imports(items: &[syn::Item]) -> TypeImports {
    fn collect(tree: &syn::UseTree, root: Option<&str>, imports: &mut TypeImports) {
        use syn::UseTree::*;
        match tree {
            Path(path) => {
                let first = path.ident.to_string();
                collect(&path.tree, root.or(Some(first.as_str())), imports);
            }
            Group(group) => group.items.iter().for_each(|item| collect(item, root, imports)),
            Name(name) if !matches!(root, None | Some("self" | "super" | "crate")) => {
                imports.insert(name.ident.to_string(), root.unwrap().to_string());
            }
            _ => {}
        }
    }
    let mut imports = TypeImports::new();
    for item in items {
        if let syn::Item::Use(item) = item {
            if conditional_attribute(&item.attrs).is_none() {
                collect(&item.tree, None, &mut imports);
            }
        }
    }
    imports
}

fn read_items(items: &[syn::Item], out: &mut Declarations) -> Result<()> {
    let imports = type_imports(items);
    let types = read_types(items)?;
    if !imports.is_empty() {
        for ty in &types {
            out.type_imports.insert(ty.name().to_string(), imports.clone());
        }
    }
    out.types.extend(types);
    out.docs.extend(docs_of(items));
    for item in items {
        match item {
            syn::Item::Trait(item) => {
                if let Some(attr) = conditional_contains(&item.attrs, is_module_attribute) {
                    return Err(conditional(attr).within(item.ident.to_string()));
                }
                if let Some(attr) = module_attribute(item) {
                    let args = match &attr.meta {
                        syn::Meta::List(list) => read_args(list.tokens.clone())?,
                        _ => Vec::new(),
                    };
                    let module = read_module(item, &args)?;
                    if !imports.is_empty() {
                        out.module_imports.insert(module.name.clone(), imports.clone());
                    }
                    out.modules.push(module);
                }
            }
            syn::Item::Mod(module) => {
                if crate::test_only(&module.attrs) {
                    continue;
                }
                if let Some((_, items)) = &module.content {
                    let (types, modules) = (out.types.len(), out.modules.len());
                    read_items(items, out)?;
                    if let Some(attr) = conditional_attribute(&module.attrs) {
                        let declaration = out
                            .types
                            .get(types)
                            .map(RustType::name)
                            .or_else(|| out.modules.get(modules).map(|module| module.name.as_str()));
                        if let Some(name) = declaration {
                            return Err(conditional(attr).within(format!("{}::{name}", module.ident)));
                        }
                    }
                }
            }
            _ => {}
        }
    }
    Ok(())
}
