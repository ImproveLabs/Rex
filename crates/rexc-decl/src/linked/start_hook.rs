use proc_macro2::Span;
use syn::spanned::Spanned;

use super::Platforms;
use crate::{codes, conditional, conditional_attribute, Arg, Diagnostic, Result};

/// `#[rexc::start]` on a function: what the generated link crate's `start()` calls once per process, after it installs
/// the services and registers the modules, and after the start hooks of the crates this one depends on (SERVICES.md 4).
#[derive(Clone, Debug)]
pub struct StartDecl {
    /// The function's name, which is also its path from the crate root: a start hook is public there.
    pub name: String,
    /// `#[rexc::start(host)]`: skipped when the process has no host (`rexc::has_host()`).
    pub host: bool,
    pub platforms: Platforms,
    pub span: Span,
    /// The file it is in, relative to the crate: set by whoever reads the crate's files (rexc-codegen).
    pub file: String,
}

/// Reads a start hook and its attribute's arguments (`host`, `android`, `apple`, `web`).
pub fn read_start(item: &syn::ItemFn, args: &[Arg]) -> Result<StartDecl> {
    let name = item.sig.ident.to_string();
    let shape = |span: Span, message: &str| {
        Diagnostic::new(codes::START_SHAPE, span, message.to_string())
            .within(&name)
            .help("write `#[rexc::start] pub fn name()`, re-exported at the crate root: the link crate calls `<crate>::name()`")
    };
    let (platforms, rest) = Platforms::read(args).map_err(|error| error.within(&name))?;
    let mut host = false;
    for arg in rest {
        if arg.name == "host" && arg.value.is_none() && !host {
            host = true;
        } else {
            return Err(Diagnostic::new(codes::ATTRIBUTE, arg.span, format!("unknown argument `{}`", arg.name))
                .within(&name)
                .help("a start hook takes `host` and the platforms `android`, `apple` and `web`"));
        }
    }
    if let Some(attr) = conditional_attribute(&item.attrs) {
        return Err(conditional(attr).within(&name));
    }
    let sig = &item.sig;
    if !matches!(item.vis, syn::Visibility::Public(_)) {
        return Err(shape(sig.ident.span(), "a start hook is public"));
    }
    if !sig.inputs.is_empty() || sig.variadic.is_some() {
        return Err(shape(sig.inputs.span(), "a start hook takes no parameters"));
    }
    if !sig.generics.params.is_empty() || sig.generics.where_clause.is_some() {
        return Err(shape(sig.generics.span(), "a start hook is not generic"));
    }
    if sig.asyncness.is_some()
        || !matches!(sig.safety, syn::Safety::Default)
        || sig.abi.is_some()
        || sig.constness.is_some()
    {
        return Err(shape(sig.span(), "a start hook is a plain function: not async, unsafe, extern or const"));
    }
    let unit = match &sig.output {
        syn::ReturnType::Default => true,
        syn::ReturnType::Type(_, ty) => matches!(&**ty, syn::Type::Tuple(tuple) if tuple.elems.is_empty()),
    };
    if !unit {
        return Err(shape(sig.output.span(), "a start hook returns nothing: report a failure where it happens"));
    }
    Ok(StartDecl { name, host, platforms, span: sig.ident.span(), file: String::new() })
}
