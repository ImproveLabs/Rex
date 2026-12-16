use proc_macro2::TokenStream;
use quote::quote;
use rex_decl::linked::Platforms;

/// `tokens` on the platforms named, inside `rex`'s platform macros, so Rex writes the `cfg` (as for `#[rex(android)]`
/// on a member); unchanged on every platform.
pub(super) fn on(platforms: Platforms, tokens: TokenStream) -> TokenStream {
    if platforms.is_all() {
        return tokens;
    }
    let mut out = TokenStream::new();
    if platforms.android {
        out.extend(quote! { ::rex::on_android! { #tokens } });
    }
    if platforms.apple {
        out.extend(quote! { ::rex::on_apple! { #tokens } });
    }
    if platforms.web {
        out.extend(quote! { ::rex::on_web! { #tokens } });
    }
    out
}
