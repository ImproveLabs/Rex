use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use syn::{ItemTrait, TraitItem, Type};

pub fn listener(item: &ItemTrait, decl: &rexc_decl::ListenerDecl) -> TokenStream {
    let name = &item.ident;
    let label = &decl.name;
    let hash = rexc_decl::rust_module::rust_listener_fingerprint(decl);
    let deps = super::dependencies::functions(&decl.functions);
    let names = decl.functions.iter().map(|f| &f.js_name);
    let methods = item.items.iter().zip(&decl.functions).enumerate().map(|(i, (method, f))| {
        let TraitItem::Fn(method) = method else { unreachable!() };
        let id = &method.sig.ident;
        let i = i as u32;
        let mut parameters = Vec::new();
        let mut captures = Vec::new();
        let mut values = Vec::new();
        for (index, p) in f.parameters.iter().enumerate() {
            let arg = format_ident!("arg_{index}");
            let ty = &p.rust_ty;
            parameters.push(quote!(#arg:#ty));
            if matches!(ty, Type::Reference(_)) {
                captures.push(quote!(let #arg=::rexc::js::Snapshot::snapshot(#arg);));
            } else if let Type::Path(t) = ty {
                if t.path.segments.last().unwrap().ident == "Option" && matches!(p.ty, rexc_decl::TypeRef::Optional(_)) {
                    if let syn::PathArguments::AngleBracketed(args) = &t.path.segments.last().unwrap().arguments {
                        if matches!(args.args.first(), Some(syn::GenericArgument::Type(Type::Reference(_)))) {
                            captures.push(quote!(let #arg=#arg.map(::rexc::js::Snapshot::snapshot);));
                        }
                    }
                }
            }
            values.push(quote!(::rexc::js::ToJs::to_js(#arg,call)?));
        }
        quote!(fn #id(&self,#(#parameters),*){
          #(#captures)*
          self.0.send(#i,move |call|call.notify([#(#values),*]));
        })
    });
    quote! {
    impl ::rexc::js::Visit for dyn #name{
      fn visit(deps:&mut ::rexc::js::Dependencies){deps.add(#label,#hash);#deps}
    }
    impl ::rexc::js::FromJs for ::std::boxed::Box<dyn #name>{
      fn from_js(value: ::rexc::js::Value<'_>)->::rexc::Result<Self>{
        struct Adapter(::rexc::js::Listener);
        impl #name for Adapter{#(#methods)*}
        Ok(::std::boxed::Box::new(Adapter(::rexc::js::Listener::hold(value,#label,&[#(#names),*])?)))
      }
    }
    }
}
