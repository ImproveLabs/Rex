use proc_macro2::TokenStream;
use quote::quote;
use syn::{Data, DeriveInput};

pub fn expand(input: DeriveInput) -> syn::Result<TokenStream> {
    let decl = rex_decl::read_error_codes(&input).map_err(|d| d.to_syn())?;
    let name = &input.ident;
    let Data::Enum(data) = &input.data else { unreachable!() };
    let variants: Vec<_> = data.variants.iter().map(|v| &v.ident).collect();
    let codes: Vec<_> = decl.variants.iter().map(|v| &v.code).collect();
    let messages = decl.variants.iter().map(|v| &v.message);
    Ok(quote! {
        impl ::rex::ErrorCodes for #name {
            fn code(&self)->&'static str {
                match self { #(Self::#variants=>#codes,)* }
            }
            fn message(&self)->&str {
                match self { #(Self::#variants=>#messages,)* }
            }
        }
        impl #name {
            pub fn of(error:&::rex::Error)->::std::option::Option<Self>{
                match error.code.as_str(){
                    #(#codes=>Some(Self::#variants),)*
                    _=>None
                }
            }
        }
    })
}
