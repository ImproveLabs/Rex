use proc_macro::TokenStream;

use crate::written_out::written_out;

/// `#[rexc::start]`: the function as written, checked; `rexc-codegen` records it and the link crate calls it.
pub(crate) fn start(args: TokenStream, item: TokenStream) -> TokenStream {
    let expand = || -> syn::Result<proc_macro2::TokenStream> {
        let item: syn::ItemFn = syn::parse(item)?;
        let ident = &item.sig.ident;
        written_out(
            ident,
            [(ident.span().source_text(), ident.to_string()), (item.sig.fn_token.span.source_text(), "fn".into())],
        )
        .map_err(|e| e.to_syn())?;
        let args = rexc_decl::read_args(args.into()).map_err(|e| e.to_syn())?;
        let decl = rexc_decl::linked::read_start(&item, &args).map_err(|e| e.to_syn())?;
        Ok(super::gate::on(decl.platforms, quote::quote! { #item }))
    };
    expand().unwrap_or_else(|e| e.to_compile_error()).into()
}
