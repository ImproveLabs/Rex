use proc_macro2::TokenStream;
use quote::quote;
use rexc_decl::{Arg, ConstantLanguage, MAX_SAFE_INTEGER};
use syn::{ItemConst, Type};

pub(super) fn expand(item: ItemConst, args: &[Arg]) -> syn::Result<TokenStream> {
    let export = rexc_decl::constant_export(&item, args).map_err(|error| error.to_syn())?;
    let checks = if export.languages.contains(&ConstantLanguage::TypeScript) {
        let name = &item.ident;
        let message = quote!(::core::concat!(
            "[REXC0218] ",
            ::core::module_path!(),
            "::",
            ::core::stringify!(#name),
            " exceeds TypeScript's Number.MAX_SAFE_INTEGER range",
        ));
        let checks = check(&item.ty, quote!(&#name), &message);
        if checks.is_empty() {
            checks
        } else {
            quote!(const _: () = { #checks };)
        }
    } else {
        TokenStream::new()
    };
    Ok(quote!(#item #checks))
}

/// Check the evaluated Rust value, so aliases and casts use rustc's target width and const semantics.
fn check(ty: &Type, value: TokenStream, message: &TokenStream) -> TokenStream {
    if let Some(inner) = rexc_decl::option_inner(ty) {
        let check = check(inner, quote!(__rexc_value), message);
        return if check.is_empty() {
            check
        } else {
            quote!(if let ::core::option::Option::Some(__rexc_value) = #value { #check })
        };
    }
    match ty {
        Type::Path(ty) if ty.qself.is_none() => {
            let last = ty.path.segments.last().unwrap();
            if last.arguments.is_empty() && matches!(last.ident.to_string().as_str(), "i64" | "u64" | "isize" | "usize")
            {
                quote! {
                    let __rexc_integer = *(#value) as i128;
                    ::core::assert!(__rexc_integer >= -#MAX_SAFE_INTEGER && __rexc_integer <= #MAX_SAFE_INTEGER, #message);
                }
            } else {
                TokenStream::new()
            }
        }
        Type::Paren(ty) => check(&ty.elem, value, message),
        Type::Group(ty) => check(&ty.elem, value, message),
        Type::Reference(ty) if ty.mutability.is_none() => check(&ty.elem, quote!(*(#value)), message),
        Type::Array(ty) => check_list(&ty.elem, value, message),
        Type::Slice(ty) => check_list(&ty.elem, value, message),
        Type::Tuple(ty) => {
            let checks = ty.elems.iter().enumerate().map(|(index, ty)| {
                let index = syn::Index::from(index);
                check(ty, quote!(&(#value).#index), message)
            });
            quote!(#(#checks)*)
        }
        _ => TokenStream::new(),
    }
}

fn check_list(element: &Type, value: TokenStream, message: &TokenStream) -> TokenStream {
    let check = check(element, quote!(__rexc_item), message);
    if check.is_empty() {
        return check;
    }
    quote! {{
        let __rexc_items = #value;
        let mut __rexc_index = 0;
        while __rexc_index < __rexc_items.len() {
            let __rexc_item = &__rexc_items[__rexc_index];
            #check
            __rexc_index += 1;
        }
    }}
}
