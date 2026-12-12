//! `#[rex::module]`: a module declared as a Rust trait. The declaration is read by `rex-declare`, the one reader
//! `rex-codegen` uses too, and what is wrong with it is a compile error at the line that says it.
//!
//! The expansion is a skeleton for now: the declaration is checked and the trait is kept, without the attributes
//! only the declaration reads. The generated caller and mock API come next.

use proc_macro::TokenStream;
use quote::ToTokens;

/// The attribute the reader looks for on a trait (`#[rex::module]`, or `#[module]` with it imported).
const MARKER: &str = "module";

#[proc_macro_attribute]
pub fn module(args: TokenStream, item: TokenStream) -> TokenStream {
    match expand(args.into(), item.into()) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}

fn expand(args: proc_macro2::TokenStream, item: proc_macro2::TokenStream) -> syn::Result<proc_macro2::TokenStream> {
    let mut item: syn::ItemTrait = syn::parse2(item)?;
    let _args = rex_declare::read_args(args).map_err(|d| d.to_syn())?;
    let declaration = rex_declare::read_module(&item).map_err(|d| d.to_syn())?;
    debug_assert!(MARKER == "module");
    // The member attributes are the declaration's (`#[event]`, ...): Rust itself has no such attributes.
    for trait_item in &mut item.items {
        if let syn::TraitItem::Fn(method) = trait_item {
            method.attrs.retain(|attr| attr.path().is_ident("doc") || attr.path().is_ident("allow"));
        }
    }
    let _ = declaration;
    Ok(item.into_token_stream())
}
