use std::collections::BTreeMap;
use syn::spanned::Spanned;
use syn::{ItemConst, Visibility};

use crate::{codes, Arg, Diagnostic, Result};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum ConstantLanguage {
    TypeScript,
    Kotlin,
    Swift,
}

#[derive(Clone)]
pub struct Constant {
    pub item: ItemConst,
    pub languages: Vec<ConstantLanguage>,
    pub module: String,
    pub file: String,
    pub imports: BTreeMap<String, String>,
}

pub(crate) fn constant_imports(items: &[syn::Item]) -> BTreeMap<String, String> {
    fn collect(tree: &syn::UseTree, path: &mut Vec<String>, names: &mut BTreeMap<String, String>) {
        use syn::UseTree::*;
        match tree {
            Path(part) => {
                path.push(part.ident.to_string());
                collect(&part.tree, path, names);
                path.pop();
            }
            Group(group) => group.items.iter().for_each(|item| collect(item, path, names)),
            Name(name) if !name.ident.eq("self") => {
                let name = name.ident.to_string();
                path.push(name.clone());
                names.insert(name, path.join("::"));
                path.pop();
            }
            Rename(rename) => {
                path.push(rename.ident.to_string());
                names.insert(rename.rename.to_string(), path.join("::"));
                path.pop();
            }
            _ => {}
        }
    }
    let mut imports = BTreeMap::new();
    for item in items {
        if let syn::Item::Use(item) = item {
            if item.leading_colon.is_none() && crate::conditional_attribute(&item.attrs).is_none() {
                collect(&item.tree, &mut Vec::new(), &mut imports);
            }
        }
    }
    imports
}

/// The macro validates the export markers and leaves the original Rust constant in place.
pub fn constant_languages(item: &ItemConst, args: &[Arg]) -> Result<Vec<ConstantLanguage>> {
    let error = |span, message| {
        Diagnostic::new(codes::CONSTANT_ATTRIBUTE, span, message)
            .within(item.ident.to_string())
            .help("write a pub const with #[rex::constant(typescript, kotlin, swift)], listing only the languages that need it")
    };
    if !matches!(item.vis, Visibility::Public(_)) {
        return Err(error(item.ident.span(), "a Rex constant must be public"));
    }
    if args.is_empty() {
        return Err(error(item.ident.span(), "choose at least one of typescript, kotlin and swift"));
    }
    let mut languages = Vec::new();
    for arg in args {
        let language = match (arg.name.as_str(), &arg.value) {
            ("typescript", None) => ConstantLanguage::TypeScript,
            ("kotlin", None) => ConstantLanguage::Kotlin,
            ("swift", None) => ConstantLanguage::Swift,
            _ => return Err(error(arg.span, "expected typescript, kotlin or swift")),
        };
        if languages.contains(&language) {
            return Err(error(arg.span, "this language was already listed"));
        }
        languages.push(language);
    }
    if let Some(attr) = crate::conditional_attribute(&item.attrs) {
        return Err(error(attr.span(), "an exported constant must be unconditional"));
    }
    Ok(languages)
}

pub(crate) fn is_constant_attribute(meta: &syn::Meta) -> bool {
    let path = &meta.path().segments;
    meta.path().is_ident("constant") || path.len() == 2 && path[0].ident == "rex" && path[1].ident == "constant"
}
