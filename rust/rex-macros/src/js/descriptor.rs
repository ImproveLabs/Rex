use super::argument::argument;
use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use rex_decl::RustModuleDecl;
use syn::{ImplItem, ItemImpl, Visibility};

pub fn descriptor(item: &ItemImpl, decl: &RustModuleDecl) -> TokenStream {
    let ty = &decl.self_ty;
    let name = &decl.js_name;
    let fingerprint = format!("{:016x}", rex_decl::rust_module::rust_module_fingerprint(decl));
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
        let handle_error = function.error.as_ref().map(|_| quote! {.map_err(::rex::ErrorCodes::into_error)?});
        quote! {{
            unsafe extern "C" fn trampoline(api:*const ::rex::js::Api, raw:*mut ::std::ffi::c_void)
                -> *const ::std::ffi::c_void {
                unsafe {
                    ::rex::js::invoke(api,raw,|call|{
                        #(#locals)*
                        let result=<#ty>::#method(#(#args),*) #handle_error;
                        ::rex::js::ToJs::to_js(result,call)
                    })
                }
            }
            unsafe { ::rex::js::Member::new(#js_name, #arity, trampoline) }
        }}
    });
    quote! {
        impl #ty {
            pub const REX_JS: ::rex::js::Module = ::rex::js::Module::new(#name,#fingerprint,&[#(#members),*]);
        }
    }
}
