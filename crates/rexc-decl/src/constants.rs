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
    pub export: ConstantExport,
    pub module: String,
    pub file: String,
    pub imports: BTreeMap<String, String>,
}

#[derive(Clone, Default)]
pub struct ConstantExport {
    pub languages: Vec<ConstantLanguage>,
    pub typescript_name: Option<String>,
}

/// The standard Option type, possibly qualified as core::option::Option or std::option::Option.
pub fn option_inner(ty: &syn::Type) -> Option<&syn::Type> {
    let syn::Type::Path(ty) = ty else { return None };
    if ty.qself.is_some() {
        return None;
    }
    let segments: Vec<_> = ty.path.segments.iter().map(|segment| segment.ident.to_string()).collect();
    let names: Vec<_> = segments.iter().map(String::as_str).collect();
    if !matches!(names.as_slice(), ["Option"] | ["core" | "std", "option", "Option"]) {
        return None;
    }
    let syn::PathArguments::AngleBracketed(arguments) = &ty.path.segments.last()?.arguments else { return None };
    match arguments.args.iter().next()? {
        syn::GenericArgument::Type(inner) if arguments.args.len() == 1 => Some(inner),
        _ => None,
    }
}

/// The greatest integer that JavaScript's number type represents safely.
pub const MAX_SAFE_INTEGER: i128 = (1 << 53) - 1;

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
pub fn constant_export(item: &ItemConst, args: &[Arg]) -> Result<ConstantExport> {
    let error = |span, message| {
        Diagnostic::new(codes::CONSTANT_ATTRIBUTE, span, message)
            .within(item.ident.to_string())
            .help("write a pub const with #[rexc::constant(typescript, kotlin, swift)], listing only the languages that need it")
    };
    if !matches!(item.vis, Visibility::Public(_)) {
        return Err(error(item.ident.span(), "a Rexc constant must be public"));
    }
    let mut export = ConstantExport::default();
    for arg in args {
        if arg.name == "name" {
            let name = arg.value.as_deref().ok_or_else(|| error(arg.span, "expected name = \"IDENTIFIER\""))?;
            if export.typescript_name.is_some() {
                return Err(error(arg.span, "the TypeScript name was already specified"));
            }
            use syn::ext::IdentExt;
            use syn::parse::Parser;
            let normalized = name.replace('$', "a");
            let valid = name == "_"
                || syn::Ident::parse_any.parse_str(&normalized).is_ok_and(|ident| ident == normalized.as_str());
            if !valid || name.starts_with("r#") || crate::names::is_javascript_reserved(name) {
                return Err(error(arg.span, "the TypeScript name must be a valid export identifier"));
            }
            export.typescript_name = Some(name.to_string());
            continue;
        }
        let language = match (arg.name.as_str(), &arg.value) {
            ("typescript", None) => ConstantLanguage::TypeScript,
            ("kotlin", None) => ConstantLanguage::Kotlin,
            ("swift", None) => ConstantLanguage::Swift,
            _ => return Err(error(arg.span, "expected typescript, kotlin or swift")),
        };
        if export.languages.contains(&language) {
            return Err(error(arg.span, "this language was already listed"));
        }
        export.languages.push(language);
    }
    if let Some(attr) = crate::conditional_attribute(&item.attrs) {
        return Err(error(attr.span(), "an exported constant must be unconditional"));
    }
    if export.languages.is_empty() {
        return Err(error(item.ident.span(), "choose at least one of typescript, kotlin and swift"));
    }
    if export.typescript_name.is_some() && !export.languages.contains(&ConstantLanguage::TypeScript) {
        return Err(error(item.ident.span(), "name is available only when exporting to TypeScript"));
    }
    Ok(export)
}

pub(crate) fn is_constant_attribute(meta: &syn::Meta) -> bool {
    let path = &meta.path().segments;
    meta.path().is_ident("constant") || path.len() == 2 && path[0].ident == "rexc" && path[1].ident == "constant"
}
