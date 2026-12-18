use proc_macro2::Span;
use syn::spanned::Spanned;

use super::Platforms;
use crate::{codes, conditional, conditional_attribute, doc_text, Arg, Diagnostic, Result};

/// `#[rexc::service]` on a trait: something one crate declares and another implements, which Rust calls through
/// `rexc::service::<dyn Trait>()` and the generated link crate installs (SERVICES.md 3).
#[derive(Clone, Debug)]
pub struct ServiceDecl {
    /// The trait's name, which is also its path from the crate root: a service is public there.
    pub name: String,
    /// `#[rexc::service(optional)]`: no provider is allowed, and `rexc::try_service` is the only accessor.
    pub optional: bool,
    pub platforms: Platforms,
    pub doc: Option<String>,
    pub span: Span,
    /// The file it is in, relative to the crate: set by whoever reads the crate's files (rexc-codegen).
    pub file: String,
}

/// Reads a service trait and its attribute's arguments (`optional`, `android`, `apple`, `web`).
pub fn read_service(item: &syn::ItemTrait, args: &[Arg]) -> Result<ServiceDecl> {
    let name = item.ident.to_string();
    let shape = |span: Span, message: &str, help: &str| {
        Diagnostic::new(codes::SERVICE_SHAPE, span, message.to_string()).within(&name).help(help.to_string())
    };
    let (platforms, rest) = Platforms::read(args).map_err(|error| error.within(&name))?;
    let mut optional = false;
    for arg in rest {
        if arg.name == "optional" && arg.value.is_none() && !optional {
            optional = true;
        } else {
            return Err(Diagnostic::new(codes::ATTRIBUTE, arg.span, format!("unknown argument `{}`", arg.name))
                .within(&name)
                .help("a service takes `optional` and the platforms `android`, `apple` and `web`"));
        }
    }
    if let Some(attr) = conditional_attribute(&item.attrs) {
        return Err(conditional(attr).within(&name));
    }
    if !matches!(item.vis, syn::Visibility::Public(_)) {
        return Err(shape(
            item.ident.span(),
            "a service is public",
            "write `pub trait`, and re-export it at the crate root: the link crate names it `<crate>::<Trait>`",
        ));
    }
    if !item.generics.params.is_empty() || item.generics.where_clause.is_some() {
        return Err(shape(
            item.generics.span(),
            "a service trait is not generic",
            "take the types as method parameters",
        ));
    }
    if item.unsafety.is_some() || item.modifiers.auto_token.is_some() {
        return Err(shape(item.ident.span(), "a service trait is a plain trait", "remove `unsafe` or `auto`"));
    }
    let supertraits: Vec<String> = item
        .supertraits
        .iter()
        .filter_map(|bound| match bound {
            syn::TypeParamBound::Trait(bound) => bound.path.segments.last().map(|s| s.ident.to_string()),
            _ => None,
        })
        .collect();
    if !supertraits.iter().any(|s| s == "Send") || !supertraits.iter().any(|s| s == "Sync") {
        return Err(shape(
            item.ident.span(),
            "a service trait is `Send + Sync`: its provider is shared by every thread",
            &format!("write `pub trait {name}: Send + Sync`"),
        ));
    }
    for member in &item.items {
        let syn::TraitItem::Fn(method) = member else {
            return Err(shape(
                member.span(),
                "a service trait declares only methods",
                "move associated types and constants out of the trait: `dyn Trait` cannot name them",
            ));
        };
        let place = format!("{name}::{}", method.sig.ident);
        let method_shape = |span: Span, message: &str, help: &str| shape(span, message, help).within(&place);
        let receiver = method.sig.receiver();
        if !receiver.is_some_and(|r| matches!(r.kind, syn::ReceiverKind::Reference(_, _, None))) {
            return Err(method_shape(
                method.sig.span(),
                "a service method takes `&self`",
                "the provider is shared: keep mutable state behind a lock or an atomic in the provider",
            ));
        }
        if method.sig.generics.type_params().next().is_some() || method.sig.generics.const_params().next().is_some() {
            return Err(method_shape(
                method.sig.generics.span(),
                "a service method is not generic: `dyn Trait` cannot call it",
                "take `&dyn Trait` or a concrete type instead",
            ));
        }
        if method.sig.asyncness.is_some() {
            return Err(method_shape(
                method.sig.span(),
                "a service method is not `async`: `dyn Trait` cannot call it",
                "return a boxed future (`rexc::BoxFuture`) instead",
            ));
        }
        let mentions = |tokens: proc_macro2::TokenStream, word: &str| mentions(tokens, word);
        let inputs = method.sig.inputs.iter().skip(1);
        let output = &method.sig.output;
        if inputs
            .clone()
            .any(|input| mentions(quote::quote!(#input), "impl") || mentions(quote::quote!(#input), "Self"))
            || mentions(quote::quote!(#output), "impl")
            || mentions(quote::quote!(#output), "Self")
        {
            return Err(method_shape(
                method.sig.output.span(),
                "a service method names neither `Self` nor `impl Trait` outside its receiver: `dyn Trait` cannot call it",
                "take `&dyn Trait` and return a concrete or boxed type",
            ));
        }
    }
    Ok(ServiceDecl {
        name: name.clone(),
        optional,
        platforms,
        doc: doc_text(&item.attrs),
        span: item.ident.span(),
        file: String::new(),
    })
}

/// Whether `word` is one of the identifiers in `tokens`, at any depth.
fn mentions(tokens: proc_macro2::TokenStream, word: &str) -> bool {
    tokens.into_iter().any(|token| match token {
        proc_macro2::TokenTree::Ident(ident) => ident == word,
        proc_macro2::TokenTree::Group(group) => mentions(group.stream(), word),
        _ => false,
    })
}
