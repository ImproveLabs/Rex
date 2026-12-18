use std::collections::BTreeSet;

use proc_macro2::Span;
use syn::ext::IdentExt;
use syn::spanned::Spanned;
use syn::{Data, DeriveInput, Fields, Meta};

use crate::{codes, conditional_attribute, doc_text, read_args, Diagnostic, Result};

/// The codes and messages declared by a `rexc::ErrorCodes` enum.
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
    pub fields: Vec<(String, crate::Shape)>,
    pub template: Vec<MessagePart>,
}

#[derive(Clone, Debug)]
pub enum MessagePart {
    Text(String),
    Field(String),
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
                .help("write an enum with one variant per error"));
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
            if matches!(variant.fields, Fields::Unnamed(_)) {
                return Err(at(span, "a declared error is a unit or named-field variant")
                    .within(&place)
                    .help("name the variant's fields"));
            }
            let mut fields = Vec::new();
            let mut properties = BTreeSet::new();
            for field in &variant.fields {
                let ident = field.ident.as_ref().unwrap();
                let name = ident.unraw().to_string();
                if let Some(attr) = conditional_attribute(&field.attrs) {
                    return Err(crate::conditional(attr).within(format!("{place}.{name}")));
                }
                let property = crate::names::lower_camel(&name);
                if property == "code" || !properties.insert(property) {
                    return Err(at(
                        ident.span(),
                        "an error field must have a distinct property name and cannot be named code",
                    )
                    .within(format!("{place}.{name}")));
                }
                let shape = crate::shape(&field.ty).map_err(|e| e.within(format!("{place}.{name}")))?;
                if name == "message" && shape != crate::Shape::String {
                    return Err(at(ident.span(), "the message field must be a String").within(&place));
                }
                fields.push((name, shape));
            }
            if let Some(attr) = conditional_attribute(&variant.attrs) {
                return Err(at(attr.span(), "a declared error is unconditional")
                    .within(&place)
                    .help("declare the variant unconditionally"));
            }
            let help = || {
                at(span, "expected one code and at most one message")
                    .within(&place)
                    .help("write `#[rexc(code = \"ERR_EXAMPLE\")]`, optionally with `message = \"…\"`")
            };
            let mut code = None;
            let mut message = None;
            for attr in variant.attrs.iter().filter(|attr| attr.path().is_ident("rexc")) {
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
            let explicit = message.or_else(|| doc.clone());
            let template = match explicit.as_ref() {
                Some(value)
                    if matches!(variant.fields, Fields::Named(_))
                        && !fields.iter().any(|(name, _)| name == "message") =>
                {
                    message_template(value, &fields).map_err(|problem| at(span, &problem).within(&place))?
                }
                _ => Vec::new(),
            };
            let message = explicit.unwrap_or_else(|| code.clone());
            variants.push(ErrorCode { name: variant_name, code, message, doc, span, fields, template });
        }
        Ok(ErrorCodesDecl { name: name.clone(), doc: doc_text(&input.attrs), variants, span: input.ident.span() })
    };
    read().map_err(|error: Diagnostic| error.within(name))
}

fn message_template(value: &str, fields: &[(String, crate::Shape)]) -> std::result::Result<Vec<MessagePart>, String> {
    let mut parts = Vec::new();
    let mut text = String::new();
    let mut chars = value.chars().peekable();
    while let Some(ch) = chars.next() {
        match ch {
            '{' | '}' if chars.next_if_eq(&ch).is_some() => text.push(ch),
            '{' => {
                if !text.is_empty() {
                    parts.push(MessagePart::Text(std::mem::take(&mut text)));
                }
                let name: String = std::iter::from_fn(|| chars.next_if(|&c| c != '}')).collect();
                if chars.next_if_eq(&'}').is_none() || !fields.iter().any(|(field, _)| *field == name) {
                    return Err(format!("error message template names an unknown or unclosed field: `{name}`"));
                }
                parts.push(MessagePart::Field(name));
            }
            '}' => return Err("unmatched `}` in the error message template".into()),
            _ => text.push(ch),
        }
    }
    if !text.is_empty() {
        parts.push(MessagePart::Text(text));
    }
    Ok(parts)
}

/// Whether this attribute declares Rexc error codes.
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
                        && path.segments[0].ident == "rexc"
                        && path.segments[1].ident == "ErrorCodes"
            })
        },
    )
}
