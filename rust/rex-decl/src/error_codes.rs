use std::collections::BTreeSet;

use proc_macro2::Span;
use syn::ext::IdentExt;
use syn::spanned::Spanned;
use syn::{Data, DeriveInput, Fields, Meta};

use crate::{codes, conditional_attribute, doc_text, read_args, Diagnostic, Result};

/// The codes and messages declared by a `rex::ErrorCodes` enum.
#[derive(Clone, Debug)]
pub struct ErrorCodesDecl {
    pub name: String,
    pub doc: Option<String>,
    pub variants: Vec<ErrorCode>,
    pub span: Span,
}

#[derive(Clone, Debug)]
pub struct ErrorCode {
    pub name: String,
    pub code: String,
    pub message: String,
    pub doc: Option<String>,
    pub span: Span,
}

pub fn read_error_codes(input: &DeriveInput) -> Result<ErrorCodesDecl> {
    let name = input.ident.unraw().to_string();
    let at = |span, message: &str| Diagnostic::new(codes::ERROR_CODES, span, message);
    let read = || {
        if let Some(attr) = conditional_attribute(&input.attrs) {
            return Err(
                at(attr.span(), "a declared error enum is unconditional").help("keep the error enum unconditional")
            );
        }
        let Data::Enum(data) = &input.data else {
            return Err(at(input.ident.span(), "declared error codes are an enum")
                .help("write an enum with one unit variant per error"));
        };
        if !input.generics.params.is_empty() || input.generics.where_clause.is_some() {
            return Err(at(input.generics.span(), "a declared error enum is never generic")
                .help("declare a concrete error enum"));
        }
        let mut variants = Vec::new();
        let mut used = BTreeSet::new();
        for variant in &data.variants {
            let variant_name = variant.ident.unraw().to_string();
            let place = format!("{name}::{variant_name}");
            let span = variant.ident.span();
            if !matches!(variant.fields, Fields::Unit) {
                return Err(at(span, "a declared error is a unit variant").within(&place).help(
                    "make the variant a unit and declare its message with documentation or `#[rex(message = \"…\")]`",
                ));
            }
            if let Some(attr) = conditional_attribute(&variant.attrs) {
                return Err(at(attr.span(), "a declared error is unconditional")
                    .within(&place)
                    .help("declare the variant unconditionally"));
            }
            let help = || {
                at(span, "expected one code and at most one message")
                    .within(&place)
                    .help("write `#[rex(code = \"ERR_EXAMPLE\")]`, optionally with `message = \"…\"`")
            };
            let mut code = None;
            let mut message = None;
            for attr in variant.attrs.iter().filter(|attr| attr.path().is_ident("rex")) {
                let Meta::List(list) = &attr.meta else { return Err(help()) };
                for arg in read_args(list.tokens.clone())? {
                    match (arg.name.as_str(), arg.value.filter(|s| !s.is_empty())) {
                        ("code", Some(value)) if code.is_none() => code = Some(value),
                        ("message", Some(value)) if message.is_none() => message = Some(value),
                        _ => return Err(help()),
                    }
                }
            }
            let code = code.ok_or_else(help)?;
            if !used.insert(code.clone()) {
                return Err(at(span, "two variants declare the same error code")
                    .within(&place)
                    .help("give each variant a distinct code"));
            }
            let doc = doc_text(&variant.attrs);
            let message = message.or_else(|| doc.clone()).unwrap_or_else(|| code.clone());
            variants.push(ErrorCode { name: variant_name, code, message, doc, span });
        }
        Ok(ErrorCodesDecl { name: name.clone(), doc: doc_text(&input.attrs), variants, span: input.ident.span() })
    };
    read().map_err(|error: Diagnostic| error.within(name))
}

/// Whether this attribute declares Rex error codes.
pub(crate) fn is_error_codes(meta: &Meta) -> bool {
    let Meta::List(list) = meta else { return false };
    if !list.path.is_ident("derive") {
        return false;
    }
    use syn::parse::Parser;
    syn::punctuated::Punctuated::<syn::Path, syn::Token![,]>::parse_terminated.parse2(list.tokens.clone()).is_ok_and(
        |paths| {
            paths.iter().any(|path| {
                path.is_ident("ErrorCodes")
                    || path.segments.len() == 2
                        && path.segments[0].ident == "rex"
                        && path.segments[1].ident == "ErrorCodes"
            })
        },
    )
}
