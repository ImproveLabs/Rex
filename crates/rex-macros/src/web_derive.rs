//! Derive the plain JavaScript wire format alongside the binary codec.
use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use rex_decl::{
    names::{lower_camel, raw_value},
    Derive,
};
use syn::{ext::IdentExt, Data, DeriveInput, Fields};

pub fn expand(input: &DeriveInput, kind: Derive) -> syn::Result<TokenStream> {
    let name = &input.ident;
    let (read, write) = match (&input.data, kind) {
        (Data::Struct(record), Derive::Record) => {
            let fields: Vec<_> = record.fields.iter().map(|f| f.ident.as_ref().unwrap()).collect();
            let keys: Vec<_> = fields.iter().map(|id| lower_camel(&id.unraw().to_string())).collect();
            (
                quote! {
                    let obj = wire::as_object(value)?;
                    Ok(Self { #(#fields: wire::field(&obj, #keys)?,)* })
                },
                quote! {
                    let obj = wire::Object::new();
                    #(wire::set(&obj, #keys, wire::JsArg::to_js_value(&self.#fields));)*
                    obj.into()
                },
            )
        }
        (Data::Enum(data), Derive::Enum) => {
            let ids: Vec<_> = data.variants.iter().map(|v| &v.ident).collect();
            let raws: Vec<_> = ids.iter().map(|id| raw_value(&id.unraw().to_string())).collect();
            let known = raws.join(", ");
            (
                quote! {
                    match wire::read_string(value)?.as_str() {
                        #(#raws => Ok(Self::#ids),)*
                        other => Err(::rex::Error::new("ERR_REX_ARGUMENT",
                            format!("expected {} ({}), got '{}'", stringify!(#name), #known, other))),
                    }
                },
                quote! { wire::write_string(self.raw_value()) },
            )
        }
        (Data::Enum(data), Derive::Union) => {
            let tag = rex_decl::read_union_tag(input).map_err(|e| e.to_syn())?.name;
            let mut read = Vec::new();
            let mut write = Vec::new();
            let mut known = Vec::new();
            for variant in &data.variants {
                let case = &variant.ident;
                let raw = raw_value(&case.unraw().to_string());
                let (construct, pattern, object) = match &variant.fields {
                    Fields::Unit => (quote! {}, quote! {}, quote!(wire::Object::new())),
                    Fields::Unnamed(_) => (
                        quote!((wire::JsArg::from_js(value)?)),
                        quote!((inner)),
                        quote!(wire::as_object(&wire::JsArg::to_js_value(inner)).expect("union record")),
                    ),
                    Fields::Named(fields) => {
                        let ids: Vec<_> = fields.named.iter().map(|f| f.ident.as_ref().unwrap()).collect();
                        let vars: Vec<_> = (0..ids.len()).map(|i| format_ident!("field_{i}")).collect();
                        let keys: Vec<_> = ids.iter().map(|id| lower_camel(&id.unraw().to_string())).collect();
                        (
                            quote! {{ #(#ids: wire::field(&obj, #keys)?,)* }},
                            quote! {{ #(#ids: #vars,)* }},
                            quote! {{
                                let obj = wire::Object::new();
                                #(wire::set(&obj, #keys, wire::JsArg::to_js_value(#vars));)*
                                obj
                            }},
                        )
                    }
                };
                read.push(quote! { #raw => Ok(Self::#case #construct), });
                write.push(quote! { Self::#case #pattern => {
                    let obj = #object;
                    wire::set(&obj, #tag, wire::write_string(#raw));
                    obj.into()
                }});
                known.push(raw);
            }
            let known = known.join(", ");
            (
                quote! {
                    let obj = wire::as_object(value)?;
                    let tag: ::std::string::String = wire::field(&obj, #tag)?;
                    match tag.as_str() {
                        #(#read)*
                        other => Err(::rex::Error::new("ERR_REX_ARGUMENT",
                            format!("expected {}.{} ({}), got '{}'", stringify!(#name), #tag, #known, other))),
                    }
                },
                if write.is_empty() {
                    quote! { match *self {} }
                } else {
                    quote! { match self { #(#write),* } }
                },
            )
        }
        _ => unreachable!("checked by read_type"),
    };
    Ok(quote! {
        ::rex::on_web! {
            const _: () = {
                use ::rex::web::js_wire as wire;
                impl wire::JsArg for #name {
                    fn from_js(value: &wire::JsValue) -> ::rex::Result<Self> { #read }
                    fn to_js_value(&self) -> wire::JsValue { #write }
                }
            };
        }
    })
}
