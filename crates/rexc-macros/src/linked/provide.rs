use proc_macro::TokenStream;
use quote::quote;
use syn::spanned::Spanned;

use crate::written_out::written_out;

/// `#[rexc::provide]`: the impl as written, and a check that the link crate can construct the provider, so that a
/// missing `Default` is an error in the provider's own crate rather than only in the link crate.
pub(crate) fn provide(args: TokenStream, item: TokenStream) -> TokenStream {
    let expand = || -> syn::Result<proc_macro2::TokenStream> {
        let item: syn::ItemImpl = syn::parse(item)?;
        let args = rexc_decl::read_args(args.into()).map_err(|e| e.to_syn())?;
        let decl = rexc_decl::linked::read_provider(&item, &args, &Default::default()).map_err(|e| e.to_syn())?;
        if let syn::Type::Path(path) = &*item.self_ty {
            let ident = &path.path.segments.last().unwrap().ident;
            written_out(
                ident,
                [(ident.span().source_text(), ident.to_string()), (item.impl_token.span.source_text(), "impl".into())],
            )
            .map_err(|e| e.to_syn())?;
        }
        let ty = &item.self_ty;
        let check = quote::quote_spanned! { ty.span() =>
            const _: fn() = || {
                fn rexc_provider<T: ::rexc::services::Provider>() {}
                rexc_provider::<#ty>();
            };
        };
        Ok(super::gate::on(decl.platforms, quote! { #item #check }))
    };
    expand().unwrap_or_else(|e| e.to_compile_error()).into()
}
