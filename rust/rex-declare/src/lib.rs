//! One reading of the declarations Rex takes from Rust: the records, enums and unions of a types file, and the module
//! traits. The attribute macro and `rex-codegen` both read declarations through this crate and nowhere else, so the two
//! never disagree about what a declaration says. Every error points at the declaration it is about ([`Diagnostic`]).

mod diagnostic;
mod module;
mod ty;
mod types;

pub use diagnostic::{Diagnostic, Result};
pub use module::{read_args, read_module, Attr, Member, ModuleDecl, Parameter, TypeRef};
pub use ty::Ty;
pub use types::{doc_text, docs_of, quote_type, read_types, shape, CaseStyle, RustType, Shape, UnionCase};

use std::collections::BTreeMap;

/// What one Rust source file declares: its types, their doc comments, and its module traits.
pub struct Declarations {
    pub types: Vec<RustType>,
    /// Doc comments by [`docs_of`]'s keys.
    pub docs: BTreeMap<String, String>,
    pub modules: Vec<ModuleDecl>,
}

/// Whether a trait is a module declaration: it carries an attribute whose last path segment is `marker`.
fn is_module(item: &syn::ItemTrait, marker: &str) -> bool {
    item.attrs.iter().any(|attr| attr.path().segments.last().is_some_and(|s| s.ident == marker))
}

/// Reads a source file: every `pub struct` and `pub enum`, and every trait carrying the `marker` attribute (the
/// module attribute's name).
pub fn read_file(source: &str, marker: &str) -> Result<Declarations> {
    let file = syn::parse_file(source)?;
    let types = read_types(&file.items)?;
    let docs = docs_of(&file.items);
    let mut modules = Vec::new();
    for item in &file.items {
        if let syn::Item::Trait(item) = item {
            if is_module(item, marker) {
                modules.push(read_module(item)?);
            }
        }
    }
    Ok(Declarations { types, docs, modules })
}

impl Declarations {
    fn find(&self, name: &str) -> Option<&RustType> {
        self.types.iter().find(|t| t.name() == name)
    }

    /// A member type with its declared names resolved, or an error at `span` naming a type nothing declares.
    pub fn resolve(&self, ty: &TypeRef, span: proc_macro2::Span) -> Result<Ty> {
        resolve_with(ty, span, &|name| self.find(name).cloned())
    }
}

/// [`Declarations::resolve`] against any set of declared types, such as several files' or another crate's.
pub fn resolve_with(ty: &TypeRef, span: proc_macro2::Span, find: &dyn Fn(&str) -> Option<RustType>) -> Result<Ty> {
    let resolve = |inner: &TypeRef| resolve_with(inner, span, find).map(Box::new);
    Ok(match ty {
        TypeRef::Scalar(name) => match *name {
            "bool" => Ty::Bool,
            "i8" => Ty::I8,
            "i16" => Ty::I16,
            "i32" => Ty::I32,
            "i64" => Ty::I64,
            "u8" => Ty::U8,
            "u16" => Ty::U16,
            "u32" => Ty::U32,
            "u64" => Ty::U64,
            "f32" => Ty::F32,
            _ => Ty::F64,
        },
        TypeRef::String => Ty::String,
        TypeRef::Bytes => Ty::Bytes,
        TypeRef::Url => Ty::Url,
        TypeRef::Date => Ty::Date,
        TypeRef::Unit => Ty::Unit,
        TypeRef::Optional(inner) => Ty::Optional(resolve(inner)?),
        TypeRef::List(inner) => Ty::List(resolve(inner)?),
        TypeRef::Map(inner) => Ty::Map(resolve(inner)?),
        TypeRef::Buffer => Ty::Buffer,
        TypeRef::SharedRef => Ty::SharedRef(String::new()),
        TypeRef::Activity => Ty::Activity,
        TypeRef::Closure { parameters, result, is_async } => Ty::Function {
            parameters: parameters.iter().map(|p| resolve_with(p, span, find)).collect::<Result<_>>()?,
            result: resolve(result)?,
            is_async: *is_async,
        },
        TypeRef::Named(name) => {
            match find(name) {
                Some(RustType::Record { .. }) => Ty::Record(name.clone()),
                Some(RustType::Enum { .. }) => Ty::Enum(name.clone()),
                Some(RustType::Union { .. }) => Ty::Union(name.clone()),
                None => return Err(Diagnostic::new(
                    span,
                    format!(
                        "`{name}` is not a record, enum or union the declarations name: declare it in the types file"
                    ),
                )),
            }
        }
    })
}
