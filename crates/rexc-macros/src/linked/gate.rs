use proc_macro2::TokenStream;
use quote::quote;
use rexc_decl::linked::Platforms;

/// `tokens` on the platforms named, inside `rexc`'s platform macros, so Rexc writes the `cfg` (as for `#[rexc(android)]`
/// on a member); unchanged on every platform.
pub(super) fn on(platforms: Platforms, tokens: TokenStream) -> TokenStream {
    if platforms.is_all() {
        return tokens;
    }
    let mut out = TokenStream::new();
    if platforms.android {
        out.extend(quote! { ::rexc::on_android! { #tokens } });
    }
    if platforms.apple {
        out.extend(quote! { ::rexc::on_apple! { #tokens } });
    }
    if platforms.web {
        out.extend(quote! { ::rexc::on_web! { #tokens } });
    }
    out
}
