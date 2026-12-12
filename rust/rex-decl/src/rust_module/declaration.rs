use std::collections::BTreeSet;

use proc_macro2::Span;
use syn::ext::IdentExt;
use syn::spanned::Spanned;
use syn::{FnArg, ImplItem, ImplItemFn, ItemImpl, Pat, PathArguments, Type, TypePath, Visibility};

use crate::names::lower_camel;
use crate::{codes, conditional_attribute, doc_text, Arg, Diagnostic, Result, TypeRef};

use super::signature::{parameter_type, return_type};

/// A module implemented by an inherent Rust impl block.
#[derive(Debug, Clone)]
pub struct RustModuleDecl {
    /// The implementing type's last path component.
    pub name: String,
    pub js_name: String,
    pub self_ty: Type,
    pub doc: Option<String>,
    pub functions: Vec<RustFunction>,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub struct RustFunction {
    pub name: String,
    pub js_name: String,
    pub parameters: Vec<RustParameter>,
    pub returns: TypeRef,
    /// The Rust result type, unwrapped from `Result<T, E>` and absent for an implicit unit result.
    pub return_ty: Option<Type>,
    pub error: Option<TypePath>,
    pub doc: Option<String>,
    pub span: Span,
}

impl RustFunction {
    /// Only trailing optional parameters can be omitted.
    pub fn min_arity(&self) -> usize {
        self.parameters
            .iter()
            .rposition(|parameter| !matches!(parameter.ty, TypeRef::Optional(_)))
            .map_or(0, |index| index + 1)
    }
}

#[derive(Debug, Clone)]
pub struct RustParameter {
    pub name: String,
    pub js_name: String,
    pub ty: TypeRef,
    /// The exact Rust spelling, including borrows the canonical type erases.
    pub rust_ty: Type,
    pub doc: Option<String>,
    pub span: Span,
}

/// Reads the same impl and attribute arguments whether called from a macro or from source scanning.
pub fn read_rust_module(item: &ItemImpl, args: &[Arg]) -> Result<RustModuleDecl> {
    let bad_impl = |span, message| {
        Diagnostic::new(codes::RUST_MODULE, span, message).help("annotate an inherent impl of a concrete named type")
    };
    let Type::Path(self_path) = &*item.self_ty else {
        return Err(bad_impl(item.self_ty.span(), "a Rust module implements a named type"));
    };
    let name = self_path.path.segments.last().unwrap().ident.unraw().to_string();
    let read = || {
        if let Some(attr) = conditional_attribute(&item.attrs) {
            return Err(unconditional(attr));
        }
        if item.trait_.is_some() || item.unsafety.is_some() || item.modifiers.defaultness.is_some() {
            return Err(bad_impl(item.impl_token.span, "a Rust module needs an inherent impl"));
        }
        if self_path.qself.is_some()
            || self_path.path.segments.iter().any(|segment| !matches!(segment.arguments, PathArguments::None))
            || !item.generics.params.is_empty()
            || item.generics.where_clause.is_some()
        {
            return Err(bad_impl(item.self_ty.span(), "a Rust module impl is never generic"));
        }
        let mut js_name = None;
        for arg in args {
            let value = arg.value.as_deref().filter(|value| !value.is_empty() && !value.contains('\0'));
            match (arg.name.as_str(), value, &js_name) {
                ("name", Some(value), None) => js_name = Some(value.to_string()),
                _ => {
                    return Err(Diagnostic::new(codes::ATTRIBUTE, arg.span, "expected one module name")
                        .help("write `#[rex::module]` or `#[rex::module(name = \"Name\")]`"))
                }
            }
        }

        let mut functions = Vec::new();
        let mut names = BTreeSet::new();
        for child in &item.items {
            let ImplItem::Fn(function) = child else { continue };
            if !matches!(function.vis, Visibility::Public(_)) {
                continue;
            }
            let function = read_function(&name, function)?;
            if !names.insert(function.js_name.clone()) {
                return Err(Diagnostic::new(
                    codes::DUPLICATE_MEMBER,
                    function.span,
                    format!("two Rust functions export the name `{}`", function.js_name),
                )
                .within(format!("{name}::{}", function.name))
                .help("rename one Rust function so the camel-case names differ"));
            }
            functions.push(function);
        }
        Ok(RustModuleDecl {
            name: name.clone(),
            js_name: js_name.unwrap_or_else(|| name.clone()),
            self_ty: (*item.self_ty).clone(),
            doc: doc_text(&item.attrs),
            functions,
            span: item.self_ty.span(),
        })
    };
    read().map_err(|error: Diagnostic| error.within(name))
}

fn read_function(module: &str, item: &ImplItemFn) -> Result<RustFunction> {
    let sig = &item.sig;
    let name = sig.ident.unraw().to_string();
    let read = || {
        if let Some(attr) = conditional_attribute(&item.attrs) {
            return Err(unconditional(attr));
        }
        if let Some(receiver) = sig.receiver() {
            return Err(Diagnostic::new(codes::RUST_FUNCTION, receiver.span(), "self receivers are not supported yet")
                .help("export an associated function without `self`"));
        }
        if let Some(token) = sig.asyncness {
            return Err(Diagnostic::new(codes::RUST_FUNCTION, token.span, "async functions are not supported yet")
                .help("export a synchronous function"));
        }
        if let syn::Safety::Unsafe(token) = sig.safety {
            return Err(Diagnostic::new(codes::RUST_FUNCTION, token.span, "a Rust export must be safe")
                .help("export a safe wrapper that checks its arguments"));
        }
        if !sig.generics.params.is_empty() || sig.generics.where_clause.is_some() {
            return Err(Diagnostic::new(codes::RUST_FUNCTION, sig.generics.span(), "a Rust export is never generic")
                .help("write a function with concrete parameter and result types"));
        }
        if sig.abi.is_some() || sig.variadic.is_some() {
            return Err(Diagnostic::new(codes::RUST_FUNCTION, sig.span(), "a Rust export has a fixed Rust signature")
                .help("remove the ABI and use a fixed list of parameters"));
        }
        if let Some(attr) = item.attrs.iter().find(|attr| attr.path().is_ident("rex")) {
            return Err(Diagnostic::new(codes::ATTRIBUTE, attr.span(), "Rust exports take no Rex member attributes")
                .help("use an ordinary `pub fn` inside the module impl"));
        }

        let mut parameters = Vec::new();
        let mut names = BTreeSet::new();
        for input in &sig.inputs {
            let FnArg::Typed(input) = input else { unreachable!("receiver already checked") };
            if let Some(attr) = conditional_attribute(&input.attrs) {
                return Err(unconditional(attr));
            }
            let Pat::Ident(binding) = &*input.pat else {
                return Err(Diagnostic::new(
                    codes::RUST_FUNCTION,
                    input.pat.span(),
                    "a Rust export names each parameter",
                )
                .help("take a named parameter and destructure it in the function body"));
            };
            if binding.by_ref.is_some() || binding.subpat.is_some() {
                return Err(Diagnostic::new(
                    codes::RUST_FUNCTION,
                    binding.span(),
                    "a Rust export needs a plain parameter name",
                )
                .help("take a named parameter and bind it again in the function body"));
            }
            let name = binding.ident.unraw().to_string();
            let js_name = lower_camel(&name);
            if !names.insert(js_name.clone()) {
                return Err(Diagnostic::new(
                    codes::RUST_FUNCTION,
                    binding.span(),
                    format!("two parameters are named `{js_name}`"),
                )
                .help("rename one parameter so the camel-case names differ"));
            }
            parameters.push(RustParameter {
                name,
                js_name,
                ty: parameter_type(&input.ty)?,
                rust_ty: (*input.ty).clone(),
                doc: doc_text(&input.attrs),
                span: binding.ident.span(),
            });
        }
        let (returns, return_ty, error) = return_type(&sig.output)?;
        Ok(RustFunction {
            name: name.clone(),
            js_name: lower_camel(&name),
            parameters,
            returns,
            return_ty,
            error,
            doc: doc_text(&item.attrs),
            span: sig.ident.span(),
        })
    };
    read().map_err(|error: Diagnostic| error.within(format!("{module}::{name}")))
}

fn unconditional(attr: &syn::Attribute) -> Diagnostic {
    Diagnostic::new(codes::CONDITIONAL, attr.span(), "a Rust export needs a single unconditional signature")
        .help("keep the export unconditional and put the conditional code in its body")
}
