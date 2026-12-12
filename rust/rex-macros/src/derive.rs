//! The derives of declared types: `rex::Encode`, `rex::Decode` and `rex::Wire` in Expo's binary format, which Kotlin
//! and Swift read and write for the generated types. A record is its fields in order; an enum its raw value, the
//! variant's name in camel case, as a string; a union an `i32` case index and then the case's values.

use proc_macro2::TokenStream;
use quote::quote;
use rex_decl::names::raw_value;
use rex_decl::Derive;
use syn::{Data, DeriveInput, Fields};

pub fn expand(input: &DeriveInput, kind: Derive) -> syn::Result<TokenStream> {
    rex_decl::read_type(input, kind).map_err(|d| d.to_syn())?;
    // An Arc in a value is a JS object handle. It has no representation in the binary codec.
    fn handle(ty: &syn::Type) -> bool {
        let syn::Type::Path(path) = ty else { return false };
        let segment = path.path.segments.last().unwrap();
        segment.ident == "Arc"
            || matches!(&segment.arguments,syn::PathArguments::AngleBracketed(args) if args.args.iter().any(|arg|matches!(arg,syn::GenericArgument::Type(inner) if handle(inner))))
    }
    if match &input.data {
        Data::Struct(s) => s.fields.iter().any(|f| handle(&f.ty)),
        Data::Enum(e) => e.variants.iter().flat_map(|v| v.fields.iter()).any(|f| handle(&f.ty)),
        _ => false,
    } {
        return Ok(TokenStream::new());
    }
    let name = &input.ident;
    let label = name.to_string();
    Ok(match (&input.data, kind) {
        (Data::Struct(data), Derive::Record) => {
            let fields: Vec<_> = data.fields.iter().map(|f| f.ident.clone().unwrap()).collect();
            let types: Vec<_> = data.fields.iter().map(|f| &f.ty).collect();
            let field_names: Vec<String> = fields.iter().map(|f| syn::ext::IdentExt::unraw(f).to_string()).collect();
            quote! {
                impl rex::Encode for #name {
                    fn encode(&self, out: &mut rex::Writer) {
                        #(rex::Encode::encode(&self.#fields, out);)*
                    }
                }
                impl rex::Decode for #name {
                    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {
                        Ok(#name { #(#fields: rex::Decode::decode(input)?,)* })
                    }
                }
                impl rex::Wire for #name {
                    fn write(text: &mut rex::wire::Text) {
                        text.record(#label, &[#((#field_names, <#types as rex::Wire>::write)),*]);
                    }
                }
            }
        }
        (Data::Enum(data), Derive::Enum) => {
            let variants: Vec<_> = data.variants.iter().map(|v| &v.ident).collect();
            let raws: Vec<String> =
                variants.iter().map(|v| raw_value(&syn::ext::IdentExt::unraw(*v).to_string())).collect();
            let unknown = format!("is not a {label}");
            quote! {
                impl #name {
                    /// The value the variant crosses as: its name in camel case.
                    pub fn raw_value(&self) -> &'static str {
                        match self { #(#name::#variants => #raws,)* }
                    }
                }
                impl rex::Encode for #name {
                    fn encode(&self, out: &mut rex::Writer) {
                        rex::Encode::encode(self.raw_value(), out)
                    }
                }
                impl rex::Decode for #name {
                    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {
                        let raw = <String as rex::Decode>::decode(input)?;
                        match raw.as_str() {
                            #(#raws => Ok(#name::#variants),)*
                            other => Err(rex::Error::new("ERR_REX_DECODE", format!("'{other}' {}", #unknown))),
                        }
                    }
                }
                impl rex::Wire for #name {
                    fn write(text: &mut rex::wire::Text) {
                        text.enumeration(#label, &[#(#raws),*]);
                    }
                }
            }
        }
        (Data::Enum(data), Derive::Union) => {
            let mut encode = Vec::new();
            let mut decode = Vec::new();
            let mut wire = Vec::new();
            for (index, variant) in data.variants.iter().enumerate() {
                let index = index as i32;
                let case = &variant.ident;
                let case_name = case.to_string();
                match &variant.fields {
                    Fields::Unit => {
                        encode.push(quote! { #name::#case => out.put_i32(#index), });
                        decode.push(quote! { #index => Ok(#name::#case), });
                        wire.push(quote! { (#case_name, None) });
                    }
                    Fields::Unnamed(fields) => {
                        let ty = &fields.unnamed[0].ty;
                        encode.push(
                            quote! { #name::#case(value) => { out.put_i32(#index); rex::Encode::encode(value, out) } },
                        );
                        decode.push(quote! { #index => Ok(#name::#case(rex::Decode::decode(input)?)), });
                        wire.push(quote! { (#case_name, Some(<#ty as rex::Wire>::write as rex::wire::Part)) });
                    }
                    Fields::Named(fields) => {
                        let names: Vec<_> = fields.named.iter().map(|f| f.ident.clone().unwrap()).collect();
                        let types: Vec<_> = fields.named.iter().map(|f| &f.ty).collect();
                        let labels: Vec<String> =
                            names.iter().map(|f| syn::ext::IdentExt::unraw(f).to_string()).collect();
                        encode.push(quote! {
                            #name::#case { #(#names),* } => { out.put_i32(#index); #(rex::Encode::encode(#names, out);)* }
                        });
                        decode
                            .push(quote! { #index => Ok(#name::#case { #(#names: rex::Decode::decode(input)?),* }), });
                        // A case with one named value crosses as that value (REX.md 5.4); with several, as a record named
                        // after the case.
                        wire.push(if types.len() == 1 {
                            let ty = types[0];
                            quote! { (#case_name, Some(<#ty as rex::Wire>::write as rex::wire::Part)) }
                        } else {
                            quote! {
                                (#case_name, Some((|text: &mut rex::wire::Text| {
                                    text.record(#case_name, &[#((#labels, <#types as rex::Wire>::write)),*])
                                }) as rex::wire::Part))
                            }
                        });
                    }
                }
            }
            let unknown = format!("is not a {label} case");
            quote! {
                impl rex::Encode for #name {
                    fn encode(&self, out: &mut rex::Writer) {
                        match self { #(#encode)* }
                    }
                }
                impl rex::Decode for #name {
                    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {
                        match input.i32()? {
                            #(#decode)*
                            other => Err(rex::Error::new("ERR_REX_DECODE", format!("{other} {}", #unknown))),
                        }
                    }
                }
                impl rex::Wire for #name {
                    fn write(text: &mut rex::wire::Text) {
                        text.union(#label, &[#(#wire),*]);
                    }
                }
            }
        }
        _ => unreachable!("read_type accepted it"),
    })
}
