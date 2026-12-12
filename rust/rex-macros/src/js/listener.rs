use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use syn::{ItemTrait, TraitItem, Type};

pub fn listener(item: &ItemTrait, decl: &rex_decl::ListenerDecl) -> TokenStream {
    let name = &item.ident;
    let label = &decl.name;
    let hash = rex_decl::rust_module::rust_listener_fingerprint(decl);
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
                captures.push(quote!(let #arg=::std::borrow::ToOwned::to_owned(#arg);));
            } else if let Type::Path(t) = ty {
                if t.path.segments.last().unwrap().ident == "Option" && matches!(p.ty, rex_decl::TypeRef::Optional(_)) {
                    if let syn::PathArguments::AngleBracketed(args) = &t.path.segments.last().unwrap().arguments {
                        if matches!(args.args.first(), Some(syn::GenericArgument::Type(Type::Reference(_)))) {
                            captures.push(quote!(let #arg=#arg.map(::std::borrow::ToOwned::to_owned);));
                        }
                    }
                }
            }
            values.push(quote!(::rex::js::ToJs::to_js(#arg,call)?));
        }
        quote!(fn #id(&self,#(#parameters),*){
          #(#captures)*
          self.0.send(#i,move |call|call.notify([#(#values),*]));
        })
    });
    quote! {
    impl ::rex::js::Visit for dyn #name{
      fn visit(deps:&mut ::rex::js::Dependencies){deps.add(#label,#hash);#deps}
    }
    impl ::rex::js::FromJs for ::std::boxed::Box<dyn #name>{
      fn from_js(value: ::rex::js::Value<'_>)->::rex::Result<Self>{
        struct Adapter(::rex::js::Listener);
        impl #name for Adapter{#(#methods)*}
        Ok(::std::boxed::Box::new(Adapter(::rex::js::Listener::hold(value,#label,&[#(#names),*])?)))
      }
    }
    }
}
