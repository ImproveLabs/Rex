use proc_macro2::TokenStream;
use quote::quote;

pub fn functions(fns: &[rexc_decl::RustFunction]) -> TokenStream {
    let types = fns.iter().flat_map(|f| f.parameters.iter().map(|p| &p.rust_ty).chain(f.return_ty.iter()));
    let errors = fns.iter().filter_map(|function| function.error.as_ref());
    quote!(#(deps.visit::<#types>();)* #(<#errors as ::rexc::js::JsError>::visit_errors(deps);)*)
}
