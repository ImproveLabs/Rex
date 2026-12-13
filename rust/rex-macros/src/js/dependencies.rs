use proc_macro2::TokenStream;
use quote::quote;

pub fn functions(fns: &[rex_decl::RustFunction]) -> TokenStream {
    let types = fns.iter().flat_map(|f| f.parameters.iter().map(|p| &p.rust_ty).chain(f.return_ty.iter()));
    quote!(#(deps.visit::<#types>();)*)
}
