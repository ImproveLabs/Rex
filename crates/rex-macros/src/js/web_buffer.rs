//! `REX_WEB`: JavaScript dispatch for pure-Rust modules on wasm.

use super::argument::argument;
use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use rex_decl::{RustFunction, RustModuleDecl, TypeRef};
use syn::{ImplItem, ItemImpl, Visibility};

fn web_supported(function: &RustFunction) -> bool {
    if function.parameters.iter().any(|p| {
        let syn::Type::Path(path) = &p.rust_ty else { return false };
        let syn::PathArguments::AngleBracketed(args) = &path.path.segments.last().unwrap().arguments else {
            return false;
        };
        matches!(args.args.first(), Some(syn::GenericArgument::Type(syn::Type::TraitObject(_))))
    }) {
        return false;
    }
    let ok = |ty: &TypeRef| !matches!(ty, TypeRef::Activity | TypeRef::SharedRef);
    function.parameters.iter().all(|p| ok(&p.ty)) && ok(&function.returns)
}

pub fn web_buffer(item: &ItemImpl, decl: &RustModuleDecl, object: bool) -> TokenStream {
    let ty = &decl.self_ty;
    let name = &decl.js_name;
    let methods = item.items.iter().filter_map(|i| match i {
        ImplItem::Fn(f) if matches!(f.vis, Visibility::Public(_)) => Some(&f.sig.ident),
        _ => None,
    });
    let members: Vec<TokenStream> = decl
        .functions
        .iter()
        .zip(methods)
        .filter(|(function, _)| web_supported(function))
        .map(|(function, method)| buffer_member(ty, function, method, object))
        .collect();
    quote! {
        ::rex::on_web! {
            impl #ty {
                pub const REX_WEB: ::rex::web::BufferModule = ::rex::web::BufferModule::new(
                    #name,
                    &[#(#members),*],
                );
            }
        }
    }
}

fn buffer_member(ty: &syn::Type, function: &RustFunction, method: &syn::Ident, object: bool) -> TokenStream {
    let js_name = &function.js_name;
    let mut args = Vec::new();
    let mut js_decodes = Vec::new();
    if object {
        js_decodes.push(quote! {
            let handle = <u32 as ::rex::web::JsArg>::from_js(&arr.get(0))?;
            let receiver = ::rex::web::objects::unwrap_arc::<#ty>(handle)?;
        });
    }
    for (index, p) in function.parameters.iter().enumerate() {
        let local = format_ident!("arg_{index}");
        let (owned, value) = argument(&p.rust_ty, &local);
        args.push(value);
        let slot = if object { index as u32 + 1 } else { index as u32 };
        js_decodes.push(quote! {
            let #local: #owned = <#owned as ::rex::web::JsArg>::from_export(&arr.get(#slot))?;
        });
    }
    let invoke = if object { quote!(receiver.#method(#(#args),*)) } else { quote!(<#ty>::#method(#(#args),*)) };
    let value = |call: TokenStream| match &function.error {
        Some(error) => quote! { #call.map_err(<#error as ::rex::ErrorCodes>::into_error)? },
        None => call,
    };
    let js_decode = quote! {
        let arr = ::rex::web::js_wire::Array::from(&args);
        #(#js_decodes)*
    };
    if function.is_async {
        let result = value(quote!(#invoke.await));
        return quote! {
            ::rex::web::BufferMember {
                name: #js_name,
                invoke_js: |_| Err(::rex::Error::new("ERR_REX_WEB_ASYNC_REQUIRED", #js_name)),
                invoke_js_async: Some(|args| ::std::boxed::Box::pin(async move {
                    #js_decode
                    ::rex::web::js_wire::ExportResult::into_result(#result)
                })),
            }
        };
    }
    let result = value(invoke);
    quote! {
        {
            ::rex::web::BufferMember {
                name: #js_name,
                invoke_js: |args| {
                    #js_decode
                    ::rex::web::js_wire::ExportResult::into_result(#result)
                },
                invoke_js_async: None,
            }
        }
    }
}
