use proc_macro2::TokenStream;
use quote::quote;
use syn::{Data, DeriveInput, Fields};

pub fn snapshot(input: &DeriveInput, bounds: &TokenStream) -> TokenStream {
    let name = &input.ident;
    let arm = |case: TokenStream, fields: &Fields| match fields {
        Fields::Unit => quote!(#case=>#case),
        Fields::Unnamed(_) => quote!(#case(value)=>#case(::rexc::js::Snapshot::snapshot(value))),
        Fields::Named(fields) => {
            let fields: Vec<_> = fields.named.iter().map(|f| f.ident.as_ref().unwrap()).collect();
            quote!(#case{#(#fields),*}=>#case{#(#fields: ::rexc::js::Snapshot::snapshot(#fields)),*})
        }
    };
    let arms: Vec<_> = match &input.data {
        Data::Struct(s) => vec![arm(quote!(Self), &s.fields)],
        Data::Enum(e) => e
            .variants
            .iter()
            .map(|v| {
                let id = &v.ident;
                arm(quote!(Self::#id), &v.fields)
            })
            .collect(),
        _ => unreachable!(),
    };
    quote! {
      impl ::rexc::js::Snapshot for #name #bounds {
         fn snapshot(&self)->Self{ match self{#(#arms),*} }
      }
    }
}
