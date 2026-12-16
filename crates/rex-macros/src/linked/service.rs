use proc_macro::TokenStream;
use quote::quote;

use crate::written_out::written_out;

/// `#[rex::service]`: the trait as written, and what makes `dyn Trait` a service: its slot (`rex::Service`), whether
/// `rex::service` may call it (`rex::services::Required`), and the conversion of any implementing type
/// (`rex::services::Coerce`).
pub(crate) fn service(args: TokenStream, item: TokenStream) -> TokenStream {
    let expand = || -> syn::Result<proc_macro2::TokenStream> {
        let item: syn::ItemTrait = syn::parse(item)?;
        let ident = &item.ident;
        written_out(
            ident,
            [(ident.span().source_text(), ident.to_string()), (item.trait_token.span.source_text(), "trait".into())],
        )
        .map_err(|e| e.to_syn())?;
        let args = rex_decl::read_args(args.into()).map_err(|e| e.to_syn())?;
        let decl = rex_decl::linked::read_service(&item, &args).map_err(|e| e.to_syn())?;
        let name = ident.to_string();
        let required = (!decl.optional).then(|| quote! { impl ::rex::services::Required for dyn #ident {} });
        Ok(super::gate::on(
            decl.platforms,
            quote! {
                #item

                impl ::rex::Service for dyn #ident {
                    const NAME: &'static str = ::core::concat!(::core::module_path!(), "::", #name);

                    fn slot() -> &'static ::rex::services::Slot<Self> {
                        static SLOT: ::rex::services::Slot<dyn #ident> = ::rex::services::Slot::new();
                        &SLOT
                    }
                }

                #required

                impl<P: #ident + 'static> ::rex::services::Coerce<P> for dyn #ident {
                    fn coerce(provider: ::std::boxed::Box<P>) -> ::std::boxed::Box<Self> {
                        provider
                    }
                }
            },
        ))
    };
    expand().unwrap_or_else(|e| e.to_compile_error()).into()
}
