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

/// What Rust source declares: its types, their doc comments, and its modules.
#[derive(Default)]
pub struct Declarations {
    pub types: Vec<RustType>,
    /// Doc comments by [`docs_of`]'s keys.
    pub docs: BTreeMap<String, String>,
    pub modules: Vec<ModuleDecl>,
}

/// Whether a trait is a module declaration: it carries `#[rex::module]` (or `#[module]`, imported).
fn module_attribute(item: &syn::ItemTrait) -> Option<&syn::Attribute> {
    item.attrs.iter().find(|attr| {
        let segments: Vec<String> = attr.path().segments.iter().map(|s| s.ident.to_string()).collect();
        segments == ["rex", "module"] || segments == ["module"]
    })
}

/// Reads one source file's declarations, and those of its inline `mod` blocks.
pub fn read_file(source: &str) -> Result<Declarations> {
    let file = syn::parse_file(source)?;
    let mut out = Declarations::default();
    read_items(&file.items, &mut out)?;
    Ok(out)
}

fn read_items(items: &[syn::Item], out: &mut Declarations) -> Result<()> {
    out.types.extend(read_types(items)?);
    out.docs.extend(docs_of(items));
    for item in items {
        match item {
            syn::Item::Trait(item) => {
                if let Some(attr) = module_attribute(item) {
                    let args = match &attr.meta {
                        syn::Meta::List(list) => read_args(list.tokens.clone())?,
                        _ => Vec::new(),
                    };
                    out.modules.push(read_module(item, &args)?);
                }
            }
            syn::Item::Mod(module) => {
                if let Some((_, items)) = &module.content {
                    read_items(items, out)?;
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
    }

    /// The declared type named `name`.
    pub fn find(&self, name: &str) -> Option<&RustType> {
        self.types.iter().find(|t| t.name() == name)
    }
}
