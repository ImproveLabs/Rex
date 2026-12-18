use proc_macro2::Span;
use syn::spanned::Spanned;

use super::Platforms;
use crate::{codes, conditional, conditional_attribute, quote_type, Arg, Diagnostic, Result, TypeImports};

/// The service a provider implements, as the generated link crate names it: `<crate>::<Trait>`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServicePath {
    /// The crate the trait comes from, as the provider's crate imports it, or `None` for its own crate.
    pub krate: Option<String>,
    /// The trait's name: a service is public at its crate's root.
    pub name: String,
}

/// `#[rexc::provide]` on `impl Service for Type`: the type the link crate constructs (`Default`) and installs as the
/// process's provider of the service.
#[derive(Clone, Debug)]
pub struct ProviderDecl {
    /// The type's name, which is also its path from the crate root: a provider is public there.
    pub ty: String,
    pub service: ServicePath,
    pub platforms: Platforms,
    pub span: Span,
    /// The file it is in, relative to the crate: set by whoever reads the crate's files (rexc-codegen).
    pub file: String,
}

/// Reads a provider impl. `imports` are the file's `use` items, which say which crate a trait named alone is from.
pub fn read_provider(item: &syn::ItemImpl, args: &[Arg], imports: &TypeImports) -> Result<ProviderDecl> {
    let place = quote_type(&item.self_ty);
    let shape = |span: Span, message: &str| {
        Diagnostic::new(codes::PROVIDER_SHAPE, span, message.to_string()).within(&place).help(
            "write `#[rexc::provide] impl Service for Provider` on a public, non-generic type that implements `Default`",
        )
    };
    let (platforms, rest) = Platforms::read(args).map_err(|error| error.within(&place))?;
    if let Some(arg) = rest.first() {
        return Err(Diagnostic::new(codes::ATTRIBUTE, arg.span, format!("unknown argument `{}`", arg.name))
            .within(&place)
            .help("a provider takes the platforms `android`, `apple` and `web`"));
    }
    if let Some(attr) = conditional_attribute(&item.attrs) {
        return Err(conditional(attr).within(&place));
    }
    let Some((trait_path, _)) = &item.trait_ else {
        return Err(shape(item.self_ty.span(), "a provider implements a service trait"));
    };
    if item.modifiers.polarity.is_some() || item.unsafety.is_some() || item.modifiers.defaultness.is_some() {
        return Err(shape(item.impl_token.span, "a provider is a plain trait impl"));
    }
    if !item.generics.params.is_empty() || item.generics.where_clause.is_some() {
        return Err(shape(item.generics.span(), "a provider is not generic: the link crate constructs one type"));
    }
    let syn::Type::Path(self_ty) = &*item.self_ty else {
        return Err(shape(item.self_ty.span(), "a provider is a named type"));
    };
    let ty = match self_ty.path.segments.iter().collect::<Vec<_>>()[..] {
        [segment] if self_ty.qself.is_none() && segment.arguments.is_none() => segment.ident.to_string(),
        _ => {
            return Err(shape(
                item.self_ty.span(),
                "a provider is named alone, as declared in the crate: the link crate names it `<crate>::<Type>`",
            ))
        }
    };
    if trait_path.segments.iter().any(|segment| !segment.arguments.is_none()) {
        return Err(shape(trait_path.span(), "a service trait takes no generic arguments"));
    }
    let segments: Vec<String> = trait_path.segments.iter().map(|s| s.ident.to_string()).collect();
    let name = segments.last().cloned().unwrap_or_default();
    let krate = match segments.first().map(String::as_str) {
        _ if segments.len() == 1 => imports.get(&name).cloned(),
        Some("crate" | "self" | "super") => None,
        Some(first) => Some(String::from(first)),
        None => None,
    };
    Ok(ProviderDecl { ty, service: ServicePath { krate, name }, platforms, span: self_ty.span(), file: String::new() })
}
