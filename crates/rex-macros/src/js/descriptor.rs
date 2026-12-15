use super::argument::argument;
use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use rex_decl::RustModuleDecl;
use syn::{ImplItem, ItemImpl, Visibility};

pub fn descriptor(item: &ItemImpl, decl: &RustModuleDecl, object: bool) -> TokenStream {
    let ty = &decl.self_ty;
    let name = &decl.js_name;
    let fingerprint = rex_decl::rust_module::rust_module_fingerprint(decl);
    let deps = super::dependencies::functions(&decl.functions);
    // Keep raw identifiers as written in the original impl.
    let methods = item.items.iter().filter_map(|i| match i {
        ImplItem::Fn(f) if matches!(f.vis, Visibility::Public(_)) => Some(&f.sig.ident),
        _ => None,
    });
    let members = decl.functions.iter().zip(methods).map(|(function, method)| {
        let js_name = &function.js_name;
        let arity = function.parameters.len() as u32;
        let mut locals = Vec::new();
        let mut args = Vec::new();
        for (index, p) in function.parameters.iter().enumerate() {
            let local = format_ident!("arg_{index}");
            let label = &p.js_name;
            let (owned, value) = argument(&p.rust_ty, &local);
            locals.push(quote! {let #local:#owned=call.argument(#index,#label)?;});
            args.push(value);
        }
        let (receiver, invoke) = if object {
            (quote!(let receiver=call.receiver::<#ty>()?;), quote!(receiver.#method(#(#args),*)))
        } else {
            (quote!(), quote!(<#ty>::#method(#(#args),*)))
        };
        let (body, flags) = if function.is_async {
            let spawn = if function.error.is_some() {
                quote!(call.spawn_fallible(async move { #invoke.await }))
            } else {
                quote!(call.spawn(async move { Ok(#invoke.await) }))
            };
            (spawn, quote!(.asynchronous()))
        } else {
            let flags = function.is_getter.then(|| quote!(.getter()));
            let result = if function.error.is_some() {
                quote!(match #invoke {
                    Ok(value) => ::rex::js::ToJs::to_js(value, call),
                    Err(error) => ::rex::js::JsError::raise(error, call),
                })
            } else {
                quote!(::rex::js::ToJs::to_js(#invoke, call))
            };
            (result, quote!(#flags))
        };
        quote! {{
            unsafe extern "C" fn trampoline(api:*const ::rex::js::Api, raw:*mut ::std::ffi::c_void)
                -> *const ::std::ffi::c_void {
                unsafe {
                    ::rex::js::invoke(api,raw,|call|{
                        #receiver #(#locals)* #body
                    })
                }
            }
            unsafe { ::rex::js::Member::new(#js_name, #arity, trampoline) } #flags
        }}
    });
    let module = quote! {{
     extern "C" fn fingerprint()->u64{
       let mut dependencies=::rex::js::Dependencies::default();
       let deps = &mut dependencies;
       #deps
       dependencies.finish(#fingerprint)
     }
     // wasm uses the name and fingerprint, but dispatches via REX_WEB. Its futures
     // may hold JS values across await and must not go through the Send executor.
     ::rex::js::Module::new(#name,fingerprint,&[ #(#[cfg(not(target_arch = "wasm32"))] #members),* ])
    }};
    let web = super::web_buffer::web_buffer(item, decl, object);
    if !object {
        return quote!(impl #ty{pub const REX_JS: ::rex::js::Module=#module;} #web);
    }
    let rust_name = &decl.name;
    quote! {
    unsafe impl ::rex::js::Object for #ty{
     fn descriptor()->&'static ::rex::js::Module{
        static DESCRIPTOR: ::rex::js::Module=#module;
        &DESCRIPTOR
     }
    }
    impl ::rex::js::Visit for #ty{
     fn visit(deps:&mut ::rex::js::Dependencies){
     deps.add(#rust_name,#fingerprint); #deps
     }
    }
    ::rex::on_web! {
        impl ::rex::web::js_wire::ExportResult for #ty {
            fn into_result(self) -> ::rex::Result<::rex::web::js_wire::JsValue> {
                Ok(::rex::web::js_wire::write_u32(::rex::web::objects::adopt(self)))
            }
        }
    }
    impl ::rex::js::Borrowed for #ty{type Owned=::std::sync::Arc<Self>;}
    impl ::rex::js::ToJs for #ty{
     fn to_js(self,call: ::rex::js::Call<'_>)->::rex::Result<::rex::js::Value<'_>>{
     ::rex::js::ToJs::to_js(::std::sync::Arc::new(self),call)
     }
    }
    #web
    }
}
