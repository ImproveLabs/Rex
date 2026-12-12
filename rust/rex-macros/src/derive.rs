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
    let name = &input.ident;
    let all: Vec<_> = match &input.data {
        Data::Struct(s) => s.fields.iter().map(|f| &f.ty).collect(),
        Data::Enum(e) => e.variants.iter().flat_map(|v| v.fields.iter()).map(|f| &f.ty).collect(),
        _ => unreachable!(),
    };
    // A recursive field relies on the impl being derived. Requiring that
    // impl as a precondition of itself would make trait resolution loop.
    fn recursive(ty: &syn::Type, name: &syn::Ident) -> bool {
        let syn::Type::Path(path) = ty else { return false };
        let segment = path.path.segments.last().unwrap();
        if segment.ident == *name || segment.ident == "Self" {
            return true;
        }
        let syn::PathArguments::AngleBracketed(args) = &segment.arguments else { return false };
        args.args.iter().any(|a| matches!(a,syn::GenericArgument::Type(t) if recursive(t,name)))
    }
    let codec = |ty: &syn::Type| {
        if recursive(ty, name) {
            quote!(<() as rex::fields::Field<#ty>>)
        } else {
            quote!(<__RexCodec as rex::fields::Field<#ty>>)
        }
    };
    let all = all.into_iter().filter(|t| !recursive(t, name));
    let bounds = quote! {where Self:rex::fields::Fields<Codec=__RexCodec>,#(__RexCodec:rex::fields::Field<#all>,)*};

    let label = name.to_string();
    Ok(match (&input.data, kind) {
        (Data::Struct(data), Derive::Record) => {
            let fields: Vec<_> = data.fields.iter().map(|f| f.ident.clone().unwrap()).collect();
            let types: Vec<_> = data.fields.iter().map(|f| codec(&f.ty)).collect();
            let field_names: Vec<String> = fields.iter().map(|f| syn::ext::IdentExt::unraw(f).to_string()).collect();
            quote! {
                impl<__RexCodec> rex::Encode for #name #bounds {
                    fn encode(&self, out: &mut rex::Writer) {
                        #(#types::encode(&self.#fields, out);)*
                    }
                }
                impl<__RexCodec> rex::Decode for #name #bounds {
                    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {
                        Ok(#name { #(#fields: #types::decode(input)?,)* })
                    }
                }
                impl<__RexCodec> rex::Wire for #name #bounds {
                    fn write(text: &mut rex::wire::Text) {
                        text.record(#label, &[#((#field_names, #types::write)),*]);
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
                        let ty = codec(&fields.unnamed[0].ty);
                        encode.push(quote! { #name::#case(value) => { out.put_i32(#index); #ty::encode(value, out) } });
                        decode.push(quote! { #index => Ok(#name::#case(#ty::decode(input)?)), });
                        wire.push(quote! { (#case_name, Some(#ty::write as rex::wire::Part)) });
                    }
                    Fields::Named(fields) => {
                        let names: Vec<_> = fields.named.iter().map(|f| f.ident.clone().unwrap()).collect();
                        let types: Vec<_> = fields.named.iter().map(|f| codec(&f.ty)).collect();
                        let labels: Vec<String> =
                            names.iter().map(|f| syn::ext::IdentExt::unraw(f).to_string()).collect();
                        encode.push(quote! {
                            #name::#case { #(#names),* } => { out.put_i32(#index); #(#types::encode(#names, out);)* }
                        });
                        decode.push(quote! { #index => Ok(#name::#case { #(#names: #types::decode(input)?),* }), });
                        // A case with one named value crosses as that value (REX.md 5.4); with several, as a record named
                        // after the case.
                        wire.push(if types.len() == 1 {
                            let ty = &types[0];
                            quote! { (#case_name, Some(#ty::write as rex::wire::Part)) }
                        } else {
                            quote! {
                                (#case_name, Some((|text: &mut rex::wire::Text| {
                                    text.record(#case_name, &[#((#labels, #types::write)),*])
                                }) as rex::wire::Part))
                            }
                        });
                    }
                }
            }
            let unknown = format!("is not a {label} case");
            quote! {
                impl<__RexCodec> rex::Encode for #name #bounds {
                    fn encode(&self, out: &mut rex::Writer) {
                        match self { #(#encode)* }
                    }
                }
                impl<__RexCodec> rex::Decode for #name #bounds {
                    fn decode(input: &mut rex::Reader<'_>) -> rex::Result<Self> {
                        match input.i32()? {
                            #(#decode)*
                            other => Err(rex::Error::new("ERR_REX_DECODE", format!("{other} {}", #unknown))),
                        }
                    }
                }
                impl<__RexCodec> rex::Wire for #name #bounds {
                    fn write(text: &mut rex::wire::Text) {
                        text.union(#label, &[#(#wire),*]);
                    }
                }
            }
        }
        _ => unreachable!("read_type accepted it"),
    })
}
