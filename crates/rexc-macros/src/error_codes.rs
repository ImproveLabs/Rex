use proc_macro2::TokenStream;
use quote::{format_ident, quote};
use rexc_decl::{ErrorCode, MessagePart};
use syn::{ext::IdentExt, Data, DeriveInput, Fields, Variant};

pub fn expand(input: DeriveInput) -> syn::Result<TokenStream> {
    let decl = rexc_decl::read_error_codes(&input).map_err(|d| d.to_syn())?;
    let name = &input.ident;
    let Data::Enum(data) = &input.data else { unreachable!() };
    let all = crate::fields::fields(&input);
    let binary =
        all.iter().filter(|(_, field)| field.ident.as_ref().unwrap().unraw() != "message").map(|(_, field)| &field.ty);
    let bounds =
        quote!(where Self: ::rexc::fields::Fields<Codec = __RexcCodec>, #(__RexcCodec: ::rexc::fields::Field<#binary>,)*);
    let mut codes = Vec::new();
    let mut messages = Vec::new();
    let mut encode = Vec::new();
    let mut decode = Vec::new();
    for (syntax, variant) in data.variants.iter().zip(&decl.variants) {
        let code = &variant.code;
        let pattern = pattern(syntax, |_| false);
        codes.push(quote!(#pattern => #code,));
        let (message_pattern, message) = message(syntax, variant);
        messages.push(quote!(#message_pattern => #message,));

        let case = &syntax.ident;
        if matches!(syntax.fields, Fields::Unit) {
            encode.push(quote!(#pattern => error,));
            decode.push(quote!(#code => Some(Self::#case),));
            continue;
        }
        let payload = |field: &str| field != "message";
        let pattern = self::pattern(syntax, payload);
        let mut writes = Vec::new();
        let mut reads = Vec::new();
        for field in &syntax.fields {
            let ty = &field.ty;
            let field = field.ident.as_ref().unwrap();
            if field.unraw() == "message" {
                reads.push(quote!(#field: error.message.clone(),));
            } else {
                let local = binding(&field.unraw().to_string());
                writes.push(quote!(<__RexcCodec as ::rexc::fields::Field<#ty>>::encode(#local, &mut writer);));
                reads.push(quote!(#field: <__RexcCodec as ::rexc::fields::Field<#ty>>::decode(&mut reader).ok()?,));
            }
        }
        encode.push(quote! {
            #pattern => {
                let mut writer = ::rexc::Writer::new();
                #(#writes)*
                error.with_fields(writer.into_bytes())
            },
        });
        decode.push(quote! {
            #code => {
                let mut reader = ::rexc::Reader::new(error.fields());
                let value = Self::#case { #(#reads)* };
                (reader.remaining() == 0).then_some(value)
            },
        });
    }
    #[cfg(feature = "js")]
    let js = javascript(&input, data, &decl);
    #[cfg(not(feature = "js"))]
    let js = TokenStream::new();
    let into_error = decl.variants.iter().any(|variant| !variant.fields.is_empty()).then(|| {
        quote! {
            fn into_error(self) -> ::rexc::Error {
                let error = ::rexc::Error::new(self.__rexc_code(), self.__rexc_message());
                match &self { #(#encode)* }
            }
        }
    });
    Ok(quote! {
        impl<__RexcCodec> ::rexc::ErrorCodes for #name #bounds {
            fn code(&self) -> &'static str {
                self.__rexc_code()
            }
            fn message(&self) -> ::std::borrow::Cow<'_, str> {
                self.__rexc_message()
            }
            #into_error
        }
        impl #name {
            fn __rexc_code(&self) -> &'static str {
                match *self { #(#codes)* }
            }
            fn __rexc_message(&self) -> ::std::borrow::Cow<'_, str> {
                match self { #(#messages)* }
            }
            pub fn of<__RexcCodec>(error: &::rexc::Error) -> ::std::option::Option<Self> #bounds {
                match error.code.as_str() {
                    #(#decode)*
                    _ => None,
                }
            }
        }
        #js
    })
}

fn binding(field: &str) -> syn::Ident {
    format_ident!("__rexc_field_{field}")
}

fn pattern(variant: &Variant, selected: impl Fn(&str) -> bool) -> TokenStream {
    let case = &variant.ident;
    if matches!(variant.fields, Fields::Unit) {
        return quote!(Self::#case);
    }
    let fields = variant.fields.iter().filter_map(|field| {
        let ident = field.ident.as_ref().unwrap();
        let name = ident.unraw().to_string();
        let local = binding(&name);
        selected(&name).then(|| quote!(#ident: #local,))
    });
    quote!(Self::#case { #(#fields)* .. })
}

fn message(syntax: &Variant, variant: &ErrorCode) -> (TokenStream, TokenStream) {
    if variant.fields.iter().any(|(name, _)| name == "message") {
        let local = binding("message");
        return (pattern(syntax, |name| name == "message"), quote!(::std::borrow::Cow::Borrowed(#local)));
    }
    if variant.template.is_empty() {
        let message = &variant.message;
        return (pattern(syntax, |_| false), quote!(::std::borrow::Cow::Borrowed(#message)));
    }
    let mut format = String::new();
    let mut args = Vec::new();
    for part in &variant.template {
        match part {
            MessagePart::Text(text) => format.push_str(&text.replace('{', "{{").replace('}', "}}")),
            MessagePart::Field(field) => {
                format.push_str("{}");
                args.push(binding(field));
            }
        }
    }
    (
        pattern(syntax, |name| args.contains(&binding(name))),
        quote!(::std::borrow::Cow::Owned(::std::format!(#format, #(#args),*))),
    )
}

#[cfg(feature = "js")]
fn javascript(input: &DeriveInput, data: &syn::DataEnum, decl: &rexc_decl::ErrorCodesDecl) -> TokenStream {
    let name = &input.ident;
    let all = crate::fields::fields(input);
    let (checks, bounds) = crate::js::error_bounds(name, &all);
    let types = all.iter().map(|(_, field)| &field.ty);
    let arms = data.variants.iter().zip(&decl.variants).map(|(syntax, variant)| {
        let pattern = pattern(syntax, |name| name != "message");
        let properties = variant.fields.iter().filter(|(name, _)| name != "message").map(|(name, _)| {
            let local = binding(name);
            let name = rexc_decl::names::lower_camel(name);
            quote!(fields.insert(#name, #local)?;)
        });
        if variant.fields.iter().all(|(name, _)| name == "message") {
            quote!(#pattern => None,)
        } else {
            quote!(#pattern => {
                let fields = call.object()?;
                #(#properties)*
                Some(fields)
            },)
        }
    });
    quote! {
        const _: () = {
            #checks
            impl ::rexc::js::JsError for #name #bounds {
                fn visit_errors(deps: &mut ::rexc::js::Dependencies) {
                    #(<#types as ::rexc::js::Visit>::visit(deps);)*
                }

                fn raise(self, call: ::rexc::js::Call<'_>) -> ::rexc::Result<::rexc::js::Value<'_>> {
                    let code = self.__rexc_code();
                    let message = self.__rexc_message().into_owned();
                    let fields = match self { #(#arms)* };
                    call.raise(code, &message, fields)
                }
            }
        };
    }
}
