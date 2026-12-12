//! One reading of the declarations Rex takes from Rust (REX.md): `#[rex::module]` traits and the types with a Rex
//! derive. The macros and `rex-codegen` read declarations through this crate and nowhere else, so a declaration
//! cannot mean one thing to `rustc` and another to the generator. It also holds what both derive from a declaration:
//! the canonical text and fingerprint of every member ([`canonical`]) and its Android transport ([`transport`]).
//! Every error points at the declaration it is about and has a code ([`codes`]).

pub mod canonical;
pub mod codes;
mod diagnostic;
mod module;
pub mod names;
pub mod transport;
mod ty;
mod types;

pub use diagnostic::{Diagnostic, Result};
pub use module::{
    read_args, read_module, Arg, Classes, Member, MemberKind, ModuleDecl, Only, Parameter, TypeRef, MAX_ARGUMENTS,
};
pub use ty::Ty;
pub use types::{
    derived, doc_text, docs_of, quote_type, read_type, read_types, shape, CaseStyle, Derive, RustType, Shape, UnionCase,
};

use std::collections::BTreeMap;

/// A direct Rust import from an external crate, by the imported type name.
pub type TypeImports = BTreeMap<String, String>;

/// What Rust source declares: its types, their doc comments, and its modules.
#[derive(Default)]
pub struct Declarations {
    pub types: Vec<RustType>,
    /// Doc comments by [`docs_of`]'s keys.
    pub docs: BTreeMap<String, String>,
    pub modules: Vec<ModuleDecl>,
    pub type_imports: BTreeMap<String, TypeImports>,
    pub module_imports: BTreeMap<String, TypeImports>,
}

/// Whether a trait is a module declaration: it carries `#[rex::module]` (or `#[module]`, imported).
fn module_attribute(item: &syn::ItemTrait) -> Option<&syn::Attribute> {
    item.attrs.iter().find(|attr| is_module_attribute(&attr.meta))
}

fn is_module_attribute(meta: &syn::Meta) -> bool {
    let segments: Vec<String> = meta.path().segments.iter().map(|s| s.ident.to_string()).collect();
    segments == ["rex", "module"] || segments == ["module"]
}

/// Finds a conditional attribute that can change the declaration Rex sees.
pub fn conditional_attribute(attrs: &[syn::Attribute]) -> Option<&syn::Attribute> {
    attrs.iter().find(|attr| attr.path().is_ident("cfg")).or_else(|| {
        conditional_contains(attrs, |meta| {
            let path = meta.path();
            if path.is_ident("derive") {
                return types::derive_in(meta).is_some();
            }
            // These attributes do not change the declaration's types or Rex attributes.
            !["cfg_attr", "doc", "allow", "warn", "deny", "forbid", "deprecated", "must_use"]
                .iter()
                .any(|name| path.is_ident(*name))
        })
    })
}

pub fn conditional(attr: &syn::Attribute) -> Diagnostic {
    use syn::spanned::Spanned;
    Diagnostic::new(codes::CONDITIONAL, attr.span(), "Rex cannot generate a conditional declaration")
        .help("declare it unconditionally; target a platform with `#[rex(android)]` or `#[rex(apple)]` on a member")
}

/// Checks nested `cfg_attr` payloads without treating the predicate as an attribute.
pub(crate) fn conditional_contains(
    attrs: &[syn::Attribute],
    matches: impl Fn(&syn::Meta) -> bool,
) -> Option<&syn::Attribute> {
    fn contains(meta: &syn::Meta, matches: &impl Fn(&syn::Meta) -> bool) -> bool {
        use syn::parse::Parser;
        if matches(meta) {
            return true;
        }
        match meta {
            syn::Meta::List(list) if list.path.is_ident("cfg_attr") => {
                syn::punctuated::Punctuated::<syn::Meta, syn::Token![,]>::parse_terminated
                    .parse2(list.tokens.clone())
                    .is_ok_and(|items| items.iter().skip(1).any(|nested| contains(nested, matches)))
            }
            _ => false,
        }
    }

    attrs.iter().find(|attr| attr.path().is_ident("cfg_attr") && contains(&attr.meta, &matches))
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

impl Declarations {
    /// Adds another file's declarations.
    pub fn extend(&mut self, other: Declarations) {
        self.types.extend(other.types);
        self.docs.extend(other.docs);
        self.modules.extend(other.modules);
        self.type_imports.extend(other.type_imports);
        self.module_imports.extend(other.module_imports);
    }

    /// The declared type named `name`.
    pub fn find(&self, name: &str) -> Option<&RustType> {
        self.types.iter().find(|t| t.name() == name)
    }
}
