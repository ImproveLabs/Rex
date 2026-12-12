//! Modules declared in Rust: a trait whose methods are the module's members.
//!
//! This reads a trait's syntax into [`ModuleDecl`] and checks what any spelling of a member must satisfy (a `&self`
//! receiver, named parameters, no default bodies, no generics). Which attributes mark an event or a Rust-only member,
//! and what the module attribute takes, is decided by the caller from the raw [`Attr`]s, so the surface can change
//! without a second reader.

use crate::diagnostic::{Diagnostic, Result};
use crate::types::{doc_text, quote_type, scalar_name};
use proc_macro2::Span;
use syn::spanned::Spanned;
use syn::{FnArg, GenericArgument, ItemTrait, Pat, PathArguments, ReturnType, TraitItem, Type};

/// A module as its trait declares it.
#[derive(Debug, Clone)]
pub struct ModuleDecl {
    /// The trait's name.
    pub name: String,
    pub doc: Option<String>,
    /// Attributes on the trait other than doc comments, in order (the module attribute's own arguments are the
    /// caller's to read).
    pub attrs: Vec<Attr>,
    pub members: Vec<Member>,
    pub span: Span,
}

/// One method of the trait.
#[derive(Debug, Clone)]
pub struct Member {
    pub name: String,
    pub doc: Option<String>,
    pub attrs: Vec<Attr>,
    pub is_async: bool,
    pub parameters: Vec<Parameter>,
    /// The declared result, `rex::Result<T>` unwrapped to `T`; `Unit` when the method declares none.
    pub returns: TypeRef,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct Parameter {
    pub name: String,
    pub ty: TypeRef,
    pub span: Span,
}

/// An attribute as written: `#[path(args)]`, its arguments as `name` or `name = "value"` items.
#[derive(Debug, Clone)]
pub struct Attr {
    /// The path's last segment (`event` for `#[rex::event]` and `#[event]`).
    pub name: String,
    pub args: Vec<(String, Option<String>)>,
    pub span: Span,
}

impl Attr {
    pub fn has(&self, arg: &str) -> bool {
        self.args.iter().any(|(name, _)| name == arg)
    }

    pub fn value(&self, arg: &str) -> Option<&str> {
        self.args.iter().find(|(name, _)| name == arg).and_then(|(_, value)| value.as_deref())
    }
}

/// A member's type, before declared names are resolved to records, enums or unions.
#[derive(Debug, Clone, PartialEq)]
pub enum TypeRef {
    Scalar(&'static str),
    String,
    Bytes,
    Url,
    Date,
    Unit,
    Optional(Box<TypeRef>),
    List(Box<TypeRef>),
    Map(Box<TypeRef>),
    /// A record, enum or union the declarations name.
    Named(String),
    Buffer,
    SharedRef,
    Activity,
    Closure {
        parameters: Vec<TypeRef>,
        result: Box<TypeRef>,
        is_async: bool,
    },
}

/// Reads a module trait.
pub fn read_module(item: &ItemTrait) -> Result<ModuleDecl> {
    if !item.generics.params.is_empty() {
        return Err(Diagnostic::new(item.generics.span(), "a module trait is not generic: a module has one shape"));
    }
    if let Some(bound) = item.supertraits.first() {
        return Err(Diagnostic::new(bound.span(), "a module trait has no supertraits: declare every member in it"));
    }
    let mut members = Vec::new();
    for trait_item in &item.items {
        let TraitItem::Fn(method) = trait_item else {
            return Err(Diagnostic::new(
                trait_item.span(),
                "a module trait declares methods only: an associated type or constant has no Kotlin or Swift form",
            ));
        };
        members.push(read_member(method)?);
    }
    for (index, member) in members.iter().enumerate() {
        if members[..index].iter().any(|m| m.name == member.name) {
            return Err(Diagnostic::new(member.span, format!("two members are named `{}`", member.name)));
        }
    }
    Ok(ModuleDecl {
        name: item.ident.to_string(),
        doc: doc_text(&item.attrs),
        attrs: attrs_of(&item.attrs)?,
        members,
        span: item.ident.span(),
    })
}

fn read_member(method: &syn::TraitItemFn) -> Result<Member> {
    let signature = &method.sig;
    let name = signature.ident.to_string();
    if let Some(body) = &method.default {
        return Err(Diagnostic::new(
            body.span(),
            format!("`{name}` has a body: a member is declared here and implemented in Kotlin or Swift"),
        ));
    }
    if !signature.generics.params.is_empty() {
        return Err(Diagnostic::new(
            signature.generics.span(),
            format!("`{name}` is generic: a member has one signature on every platform"),
        ));
    }
    if let syn::Safety::Unsafe(token) = &signature.safety {
        return Err(Diagnostic::new(token.span(), format!("`{name}` is unsafe: a member is safe to call")));
    }
    if let Some(variadic) = &signature.variadic {
        return Err(Diagnostic::new(variadic.span(), format!("`{name}` is variadic")));
    }
    let mut inputs = signature.inputs.iter();
    match inputs.next() {
        Some(FnArg::Receiver(receiver)) if matches!(receiver.kind, syn::ReceiverKind::Reference(_, _, None)) => {}
        Some(other) => {
            return Err(Diagnostic::new(
                other.span(),
                format!("`{name}` takes `&self`: a module is shared, so a member never takes it by value or `&mut`"),
            ))
        }
        None => {
            return Err(Diagnostic::new(
                signature.ident.span(),
                format!("`{name}` takes `&self` first: a member belongs to the module's one instance"),
            ))
        }
    }
    let mut parameters = Vec::new();
    for input in inputs {
        let FnArg::Typed(typed) = input else { unreachable!("only the first input can be a receiver") };
        let Pat::Ident(ident) = &*typed.pat else {
            return Err(Diagnostic::new(typed.pat.span(), "name the parameter: Kotlin and Swift take it by this name"));
        };
        parameters.push(Parameter {
            name: ident.ident.to_string(),
            ty: type_ref(&typed.ty, Position::Parameter)?,
            span: typed.span(),
        });
    }
    let returns = match &signature.output {
        ReturnType::Default => TypeRef::Unit,
        ReturnType::Type(_, ty) => type_ref(unwrap_result(ty), Position::Result)?,
    };
    Ok(Member {
        name,
        doc: doc_text(&method.attrs),
        attrs: attrs_of(&method.attrs)?,
        is_async: signature.asyncness.is_some(),
        parameters,
        returns,
        span: signature.ident.span(),
    })
}

/// `rex::Result<T>` as `T`; any other type as itself.
fn unwrap_result(ty: &Type) -> &Type {
    if let Type::Path(path) = ty {
        let segments: Vec<String> = path.path.segments.iter().map(|s| s.ident.to_string()).collect();
        if segments == ["rex", "Result"] || segments == ["Result"] {
            if let PathArguments::AngleBracketed(arguments) = &path.path.segments.last().unwrap().arguments {
                if let Some(GenericArgument::Type(inner)) = arguments.args.first() {
                    return inner;
                }
            }
        }
    }
    ty
}

#[derive(Clone, Copy, PartialEq)]
enum Position {
    Parameter,
    Result,
    /// Inside another type, or a closure's parameter or result.
    Nested,
}

/// A member type: owned (`String`, `Vec<T>`, `Record`) or borrowed as the generated API takes it (`&str`, `&[T]`,
/// `&Record`, `&rex::Closure<(A,), R>`).
fn type_ref(ty: &Type, position: Position) -> Result<TypeRef> {
    let at = |message: String| Diagnostic::new(ty.span(), message);
    match ty {
        Type::Reference(reference) => {
            if position != Position::Parameter {
                return Err(at(format!("`{}`: only a parameter is borrowed; write the owned type", quote_type(ty))));
            }
            if reference.mutability.is_some() {
                return Err(at(format!("`{}`: a parameter is never `&mut`", quote_type(ty))));
            }
            return match &*reference.elem {
                Type::Path(path) if path.path.is_ident("str") => Ok(TypeRef::String),
                Type::Slice(slice) => Ok(match type_ref(&slice.elem, Position::Nested)? {
                    TypeRef::Scalar("u8") => TypeRef::Bytes,
                    element => TypeRef::List(Box::new(element)),
                }),
                inner => type_ref(inner, Position::Parameter),
            };
        }
        Type::Tuple(tuple) if tuple.elems.is_empty() => return Ok(TypeRef::Unit),
        Type::Path(_) => {}
        _ => return Err(at(format!("the type `{}` has no Kotlin or Swift form", quote_type(ty)))),
    }
    let Type::Path(path) = ty else { unreachable!() };
    if path.qself.is_some() {
        return Err(at(format!("the type `{}` has no Kotlin or Swift form", quote_type(ty))));
    }
    let segments: Vec<String> = path.path.segments.iter().map(|s| s.ident.to_string()).collect();
    let last = path.path.segments.last().unwrap();
    let arguments = || -> Result<Vec<&Type>> {
        let PathArguments::AngleBracketed(arguments) = &last.arguments else {
            return Err(at(format!("`{}` needs its type arguments", quote_type(ty))));
        };
        Ok(arguments
            .args
            .iter()
            .filter_map(|a| match a {
                GenericArgument::Type(inner) => Some(inner),
                _ => None,
            })
            .collect())
    };
    let argument = |index: usize| -> Result<&Type> {
        arguments()?.get(index).copied().ok_or_else(|| at(format!("`{}` needs its type arguments", quote_type(ty))))
    };
    let name = last.ident.to_string();
    let rex = segments.len() == 2 && segments[0] == "rex";
    let bare = segments.len() == 1;
    Ok(match name.as_str() {
        "bool" | "i8" | "i16" | "i32" | "i64" | "u8" | "u16" | "u32" | "u64" | "f32" | "f64" if bare => {
            TypeRef::Scalar(scalar_name(&name))
        }
        "usize" | "isize" | "char" | "i128" | "u128" if bare => {
            return Err(at(format!("`{name}` has no Kotlin or Swift form: use a fixed-width integer or a String")))
        }
        "String" if bare => TypeRef::String,
        "Url" if rex => TypeRef::Url,
        "Date" if rex => TypeRef::Date,
        "RexBuffer" if rex => TypeRef::Buffer,
        "SharedRef" if rex => TypeRef::SharedRef,
        "ActivityId" if rex => TypeRef::Activity,
        "Option" if bare => TypeRef::Optional(Box::new(type_ref(argument(0)?, Position::Nested)?)),
        "Vec" if bare => match type_ref(argument(0)?, Position::Nested)? {
            TypeRef::Scalar("u8") => TypeRef::Bytes,
            element => TypeRef::List(Box::new(element)),
        },
        "HashMap" if bare || segments.ends_with(&["collections".into(), "HashMap".into()]) => {
            if type_ref(argument(0)?, Position::Nested)? != TypeRef::String {
                return Err(at(format!("`{}`: a dictionary's keys are strings", quote_type(ty))));
            }
            TypeRef::Map(Box::new(type_ref(argument(1)?, Position::Nested)?))
        }
        "Closure" | "AsyncClosure" if rex => {
            if position != Position::Parameter {
                return Err(at(format!(
                    "`{}`: a closure is a parameter only, not a result or a value inside another",
                    quote_type(ty)
                )));
            }
            let parameters = match argument(0)? {
                Type::Tuple(tuple) => {
                    tuple.elems.iter().map(|t| type_ref(t, Position::Nested)).collect::<Result<Vec<_>>>()?
                }
                other => {
                    return Err(Diagnostic::new(
                        other.span(),
                        "a closure's parameters are a tuple: `rex::Closure<(i32,), bool>`, `rex::Closure<(), ()>`",
                    ))
                }
            };
            TypeRef::Closure {
                parameters,
                result: Box::new(type_ref(argument(1)?, Position::Nested)?),
                is_async: name == "AsyncClosure",
            }
        }
        _ if bare && matches!(last.arguments, PathArguments::None) => TypeRef::Named(name),
        _ => return Err(at(format!("the type `{}` has no Kotlin or Swift form", quote_type(ty)))),
    })
}

/// The attributes other than doc comments, read as `#[path]`, `#[path(a, b = "c")]`.
fn attrs_of(attrs: &[syn::Attribute]) -> Result<Vec<Attr>> {
    let mut out = Vec::new();
    for attr in attrs {
        if attr.path().is_ident("doc") {
            continue;
        }
        let name = attr.path().segments.last().map(|s| s.ident.to_string()).unwrap_or_default();
        let mut args = Vec::new();
        if let syn::Meta::List(_) = &attr.meta {
            attr.parse_nested_meta(|meta| {
                let key = meta.path.segments.last().map(|s| s.ident.to_string()).unwrap_or_default();
                if meta.input.peek(syn::Token![=]) {
                    let value: syn::LitStr = meta.value()?.parse()?;
                    args.push((key, Some(value.value())));
                } else {
                    args.push((key, None));
                }
                Ok(())
            })?;
        }
        out.push(Attr { name, args, span: attr.span() });
    }
    Ok(out)
}

/// Reads the arguments a module attribute's macro receives (`#[rex::module(name = "Adder", per_activity)]`): the
/// macro gets them apart from the trait.
pub fn read_args(args: proc_macro2::TokenStream) -> Result<Vec<(String, Option<String>)>> {
    use syn::parse::Parser;
    let mut out = Vec::new();
    let parser = syn::meta::parser(|meta| {
        let key = meta.path.segments.last().map(|s| s.ident.to_string()).unwrap_or_default();
        if meta.input.peek(syn::Token![=]) {
            let value: syn::LitStr = meta.value()?.parse()?;
            out.push((key, Some(value.value())));
        } else {
            out.push((key, None));
        }
        Ok(())
    });
    parser.parse2(args)?;
    Ok(out)
}
