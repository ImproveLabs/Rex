use proc_macro2::TokenStream;
use quote::quote;
use syn::{GenericArgument, PathArguments, Type};

// Read an owned local even for a borrowed argument. Reconstruct borrows at the call site,
// so the normal Rust borrow checker enforces that they cannot outlive the invocation.
pub fn argument(ty: &Type, local: &syn::Ident) -> (TokenStream, TokenStream) {
    if let Type::Path(path) = ty {
        let last = path.path.segments.last().unwrap();
        if let PathArguments::AngleBracketed(args) = &last.arguments {
            if let Some(GenericArgument::Type(Type::TraitObject(listener))) = args.args.first() {
                if last.ident == "Arc" {
                    return (quote!(::std::boxed::Box<#listener>), quote!(::std::sync::Arc::<#listener>::from(#local)));
                }
            }
        }
    }
    match borrowed(ty, quote! {&#local}) {
        Some(pair) => pair,
        None => (quote! {#ty}, quote! {#local}),
    }
}

fn borrowed(ty: &Type, reference: TokenStream) -> Option<(TokenStream, TokenStream)> {
    if let Type::Reference(r) = ty {
        let owned = match &*r.elem {
            Type::Path(p) if p.path.is_ident("str") => quote! {::std::string::String},
            Type::Slice(s) => {
                let element = &s.elem;
                quote! {::std::vec::Vec<#element>}
            }
            t => {
                return Some((
                    quote! {<#t as ::rexc::js::Borrowed>::Owned},
                    quote!(::std::borrow::Borrow::<#t>::borrow(#reference)),
                ))
            }
        };
        return Some((owned, quote! {::std::ops::Deref::deref(#reference)}));
    }
    let Type::Path(p) = ty else { return None };
    let segment = p.path.segments.last()?;
    if segment.ident != "Option" {
        return None;
    }
    let PathArguments::AngleBracketed(args) = &segment.arguments else { return None };
    let GenericArgument::Type(t) = args.args.first()? else { return None };
    let (owned, value) = borrowed(t, quote! {inner})?;
    Some((quote! {::std::option::Option<#owned>}, quote! {(#reference).as_ref().map(|inner|#value)}))
}
