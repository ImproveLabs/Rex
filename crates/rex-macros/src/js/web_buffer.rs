//! `REX_WEB`: Expo binary dispatch for pure-Rust modules on wasm.

use super::argument::argument;
use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use rex_decl::{RustFunction, RustModuleDecl, TypeRef};
use syn::{ImplItem, ItemImpl, Visibility};

fn web_supported(function: &RustFunction) -> bool {
    if function.is_async || function.parameters.iter().any(|p| {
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
    let thunk = format_ident!("__rex_web_{}_{}", function.name, method);
    let mut decodes = Vec::new();
    let mut args = Vec::new();
    if object {
        decodes.push(quote! {
            let handle = <i32 as ::rex::Decode>::decode(&mut reader)? as u32;
            let receiver = ::rex::web::objects::unwrap_arc::<#ty>(handle)?;
        });
    }
    let mut out_buffers = Vec::new();
    for (index, p) in function.parameters.iter().enumerate() {
        let local = format_ident!("arg_{index}");
        let (owned, value) = argument(&p.rust_ty, &local);
        if p.ty == TypeRef::Buffer {
            decodes.push(quote! {
                let mut #local: #owned = <#owned as ::rex::Decode>::decode(&mut reader)?;
            });
            out_buffers.push(local.clone());
        } else {
            decodes.push(quote! {
                let #local: #owned = <#owned as ::rex::Decode>::decode(&mut reader)?;
            });
        }
        args.push(value);
    }
    let invoke = if object {
        quote!(receiver.#method(#(#args),*))
    } else {
        quote!(<#ty>::#method(#(#args),*))
    };
    let encode_ok = if function.returns == TypeRef::Unit {
        quote! {
            #invoke;
            Ok(::std::vec::Vec::new())
        }
    } else if let Some(error) = &function.error {
        quote! {
            match #invoke {
                Ok(value) => {
                    let mut writer = ::rex::Writer::new();
                    ::rex::Encode::encode(&value, &mut writer);
                    #( ::rex::Encode::encode(&#out_buffers, &mut writer); )*
                    Ok(writer.into_bytes())
                }
                Err(error) => Err(<#error as ::rex::ErrorCodes>::into_error(error)),
            }
        }
    } else {
        quote! {
            let value = #invoke;
            let mut writer = ::rex::Writer::new();
            ::rex::Encode::encode(&value, &mut writer);
            #( ::rex::Encode::encode(&#out_buffers, &mut writer); )*
            Ok(writer.into_bytes())
        }
    };
    let js_thunk = format_ident!("__rex_web_js_{}_{}", function.name, method);
    let mut js_decodes = Vec::new();
    if object {
        js_decodes.push(quote! {
            let handle = <u32 as ::rex::web::JsArg>::from_js(&arr.get(0))?;
            let receiver = ::rex::web::objects::unwrap_arc::<#ty>(handle)?;
        });
    }
    for (index, p) in function.parameters.iter().enumerate() {
        let local = format_ident!("arg_{index}");
        let (owned, _) = argument(&p.rust_ty, &local);
        let slot = if object { index as u32 + 1 } else { index as u32 };
        js_decodes.push(quote! {
            let #local: #owned = <#owned as ::rex::web::JsArg>::from_js(&arr.get(#slot))?;
        });
    }
    let ret_ty = function
        .return_ty
        .as_ref()
        .map(|ty| quote!(#ty))
        .unwrap_or_else(|| quote!(()));
    let js_encode_ok = if function.returns == TypeRef::Unit {
        quote! {
            #invoke;
            Ok(::rex::web::JsArg::into_js(()))
        }
    } else if let Some(error) = &function.error {
        let err_ty = &error;
        quote! {
            match #invoke {
                Ok(value) => Ok(<#ret_ty as ::rex::web::JsArg>::into_js(value)),
                Err(error) => Err(<#err_ty as ::rex::ErrorCodes>::into_error(error)),
            }
        }
    } else if out_buffers.is_empty() {
        quote! {
            Ok(<#ret_ty as ::rex::web::JsArg>::into_js(#invoke))
        }
    } else {
        quote! {
            let value = #invoke;
            let packed = ::js_sys::Array::new();
            packed.push(&<#ret_ty as ::rex::web::JsArg>::into_js(value));
            #(
                packed.push(&::rex::web::JsArg::into_js(#out_buffers));
            )*
            Ok(packed.into())
        }
    };
    quote! {
        {
            fn #thunk(args: &[u8]) -> ::rex::Result<::std::vec::Vec<u8>> {
                let mut reader = ::rex::Reader::new(args);
                #(#decodes)*
                #encode_ok
            }
            fn #js_thunk(args: ::wasm_bindgen::JsValue) -> ::rex::Result<::wasm_bindgen::JsValue> {
                use ::rex::web::JsArg;
                let arr = ::js_sys::Array::from(&args);
                #(#js_decodes)*
                #js_encode_ok
            }
            ::rex::web::BufferMember {
                name: #js_name,
                invoke: #thunk,
                invoke_js: #js_thunk,
            }
        }
    }
}