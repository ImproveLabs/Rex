use crate::codes;
use crate::diagnostic::Diagnostic;
use crate::types;

/// A module compiled only by the Rust test harness.
pub fn test_only(attrs: &[syn::Attribute]) -> bool {
    attrs.iter().any(|attr| {
        attr.path().is_ident("cfg") && attr.parse_args::<syn::Path>().is_ok_and(|predicate| predicate.is_ident("test"))
    })
}

/// Finds a conditional attribute that can change the declaration Rexc sees.
pub fn conditional_attribute(attrs: &[syn::Attribute]) -> Option<&syn::Attribute> {
    attrs.iter().find(|attr| attr.path().is_ident("cfg")).or_else(|| {
        conditional_contains(attrs, |meta| {
            let path = meta.path();
            if path.is_ident("derive") {
                return types::derive_in(meta).is_some();
            }
            // These attributes do not change the declaration's types or Rexc attributes.
            !["cfg_attr", "doc", "allow", "warn", "deny", "forbid", "deprecated", "must_use"]
                .iter()
                .any(|name| path.is_ident(*name))
        })
    })
}

pub fn conditional(attr: &syn::Attribute) -> Diagnostic {
    use syn::spanned::Spanned;
    Diagnostic::new(codes::CONDITIONAL, attr.span(), "Rexc cannot generate a conditional declaration")
        .help("declare it unconditionally; target a platform with `#[rexc(android)]` or `#[rexc(apple)]` on a member")
}

/// Checks nested `cfg_attr` payloads without treating the predicate as an attribute.
pub(crate) fn conditional_contains(
    attrs: &[syn::Attribute],
    matches: impl Fn(&syn::Meta) -> bool,
) -> Option<&syn::Attribute> {
    fn contains(meta: &syn::Meta, matches: &impl Fn(&syn::Meta) -> bool) -> bool {
        use syn::parse::Parser;
        if matches(meta) {
            return true;
        }
        match meta {
            syn::Meta::List(list) if list.path.is_ident("cfg_attr") => {
                syn::punctuated::Punctuated::<syn::Meta, syn::Token![,]>::parse_terminated
                    .parse2(list.tokens.clone())
                    .is_ok_and(|items| items.iter().skip(1).any(|nested| contains(nested, matches)))
            }
            _ => false,
        }
    }

    attrs.iter().find(|attr| attr.path().is_ident("cfg_attr") && contains(&attr.meta, &matches))
}
