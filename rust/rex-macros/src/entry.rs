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
    match derive::expand(&input, kind) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}
