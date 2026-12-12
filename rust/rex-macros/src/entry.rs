use crate::derive;
use crate::module;
use crate::written_out::written_out;
use proc_macro::TokenStream;

pub(super) fn constant(args: TokenStream, item: TokenStream) -> TokenStream {
    let check = || -> syn::Result<()> {
        let declaration = syn::parse(item.clone())?;
        let args = rex_decl::read_args(args.into()).map_err(|error| error.to_syn())?;
        rex_decl::constant_languages(&declaration, &args).map_err(|error| error.to_syn())?;
        Ok(())
    };
    match check() {
        Ok(()) => item,
        Err(error) => error.to_compile_error().into(),
    }
}
pub(super) fn attribute(args: TokenStream, item: TokenStream) -> TokenStream {
    match expand(args.into(), item.into()) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}

fn expand(args: proc_macro2::TokenStream, item: proc_macro2::TokenStream) -> syn::Result<proc_macro2::TokenStream> {
    if let Ok(block) = syn::parse2::<syn::ItemImpl>(item.clone()) {
        let args = rex_decl::read_args(args).map_err(|d| d.to_syn())?;
        let decl = rex_decl::read_rust_module(&block, &args).map_err(|d| d.to_syn())?;
        if let syn::Type::Path(path) = &decl.self_ty {
            let ident = &path.path.segments.last().unwrap().ident;
            written_out(
                ident,
                [(ident.span().source_text(), ident.to_string()), (block.impl_token.span.source_text(), "impl".into())],
            )
            .map_err(|d| d.to_syn())?;
        }
        #[cfg(feature = "js")]
        let exports = crate::js::descriptor(&block, &decl);
        #[cfg(not(feature = "js"))]
        let exports = proc_macro2::TokenStream::new();
        return Ok(quote::quote! {#item #exports});
    }
    let item: syn::ItemTrait = syn::parse2(item)?;
    let texts = [
        (item.ident.span().source_text(), item.ident.to_string()),
        (item.trait_token.span.source_text(), "trait".into()),
    ];
    written_out(&item.ident, texts).map_err(|d| d.to_syn())?;
    let args = rex_decl::read_args(args).map_err(|d| d.to_syn())?;
    let decl = rex_decl::read_module(&item, &args).map_err(|d| d.to_syn())?;
    Ok(module::expand(&item, &decl))
}

pub(super) fn derive(input: TokenStream, kind: rex_decl::Derive) -> TokenStream {
    let input: syn::DeriveInput = match syn::parse(input) {
        Ok(input) => input,
        Err(error) => return error.to_compile_error().into(),
    };
    let keyword = match &input.data {
        syn::Data::Struct(data) => (data.struct_token.span, "struct"),
        syn::Data::Enum(data) => (data.enum_token.span, "enum"),
        syn::Data::Union(data) => (data.union_token.span, "union"),
    };
    let texts =
        [(input.ident.span().source_text(), input.ident.to_string()), (keyword.0.source_text(), keyword.1.into())];
    if let Err(error) = written_out(&input.ident, texts) {
        return error.to_syn().to_compile_error().into();
    }
    match derive::expand(&input, kind).and_then(|codec| {
        #[cfg(feature = "js")]
        {
            let js = crate::js::conversions(&input, kind)?;
            Ok(quote::quote! {#codec #js})
        }
        #[cfg(not(feature = "js"))]
        Ok(codec)
    }) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}

pub(super) fn error_codes(input: TokenStream) -> TokenStream {
    syn::parse(input).and_then(crate::error_codes::expand).unwrap_or_else(|e| e.to_compile_error()).into()
}
