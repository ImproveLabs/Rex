use std::collections::BTreeSet;

use proc_macro2::Span;
use syn::{spanned::Spanned, ItemTrait, TraitItem, TypeParamBound};

use super::{
    declaration::{read_function, Receiver},
    RustFunction,
};
use crate::{codes, conditional_attribute, doc_text, Diagnostic, Result};

#[derive(Debug, Clone)]
pub struct ListenerDecl {
    pub name: String,
    pub doc: Option<String>,
    pub functions: Vec<RustFunction>,
    pub span: Span,
}

pub fn read_rust_listener(item: &ItemTrait) -> Result<ListenerDecl> {
    let name = item.ident.to_string();
    let error = |span, message| {
        Diagnostic::new(codes::RUST_FUNCTION, span, message)
            .within(&name)
            .help("write a non-generic Send + Sync trait with synchronous &self methods and no default bodies")
    };
    let bounds: BTreeSet<_> = item
        .supertraits
        .iter()
        .filter_map(|bound| match bound {
            TypeParamBound::Trait(bound) if bound.modifiers.require_empty().is_ok() => {
                bound.path.segments.last().map(|part| part.ident.to_string())
            }
            _ => None,
        })
        .collect();
    if !bounds.contains("Send")
        || !bounds.contains("Sync")
        || bounds.len() != 2
        || item.supertraits.len() != 2
        || !item.generics.params.is_empty()
        || item.generics.where_clause.is_some()
        || item.unsafety.is_some()
        || conditional_attribute(&item.attrs).is_some()
        || item.items.is_empty()
    {
        return Err(error(item.ident.span(), "invalid listener trait"));
    }
    let mut functions = Vec::new();
    let mut names = BTreeSet::new();
    for member in &item.items {
        let TraitItem::Fn(method) = member else {
            return Err(error(member.span(), "a listener declares only methods"));
        };
        if method.default.is_some() {
            return Err(error(method.span(), "a listener method cannot have a default body"));
        }
        let function = read_function(&name, &method.sig, &method.attrs, Receiver::Listener)?;
        if !names.insert(function.js_name.clone()) {
            return Err(Diagnostic::new(
                codes::DUPLICATE_MEMBER,
                function.span,
                "two listener methods have the same JavaScript name",
            )
            .within(format!("{name}::{}", function.name))
            .help("rename one method"));
        }
        functions.push(function);
    }
    Ok(ListenerDecl { name, doc: doc_text(&item.attrs), functions, span: item.ident.span() })
}
