//! Rex's macros: `#[rex::module]`, a module declared as a Rust trait, and the derives of the types it uses
//! (`rex::Record`, `rex::Enum`, `rex::Union`). Declarations are read by `rex-decl`, the one reader `rex-codegen` uses
//! too, and what is wrong with one is a compile error at the line that says it.
//!
//! The expansion is a skeleton for now: the declaration is checked and the trait is kept, without the attributes only
//! the declaration reads; the derives check their type. The caller API, the mocks and the codecs come next.

use proc_macro::TokenStream;
use quote::ToTokens;

#[proc_macro_attribute]
pub fn module(args: TokenStream, item: TokenStream) -> TokenStream {
    match expand(args.into(), item.into()) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}

fn expand(args: proc_macro2::TokenStream, item: proc_macro2::TokenStream) -> syn::Result<proc_macro2::TokenStream> {
    let mut item: syn::ItemTrait = syn::parse2(item)?;
    let args = rex_decl::read_args(args).map_err(|d| d.to_syn())?;
    rex_decl::read_module(&item, &args).map_err(|d| d.to_syn())?;
    // `#[rex(...)]` is the declaration's: Rust itself has no such attribute.
    let keep = |attr: &syn::Attribute| attr.path().is_ident("doc");
    for trait_item in &mut item.items {
        if let syn::TraitItem::Fn(method) = trait_item {
            method.attrs.retain(keep);
            for input in &mut method.sig.inputs {
                if let syn::FnArg::Typed(typed) = input {
                    typed.attrs.retain(keep);
                }
            }
        }
    }
    Ok(item.into_token_stream())
}

fn derive(input: TokenStream, kind: rex_decl::Derive) -> TokenStream {
    let input: syn::DeriveInput = match syn::parse(input) {
        Ok(input) => input,
        Err(error) => return error.to_compile_error().into(),
    };
    match rex_decl::read_type(&input, kind) {
        Ok(_) => TokenStream::new(),
        Err(error) => error.to_syn().to_compile_error().into(),
    }
}

/// A record: a struct with named fields, crossing as Expo's record.
#[proc_macro_derive(Record, attributes(rex))]
pub fn record(input: TokenStream) -> TokenStream {
    derive(input, rex_decl::Derive::Record)
}

/// An enum of unit variants, crossing by the variant's name in camel case.
#[proc_macro_derive(Enum, attributes(rex))]
pub fn enumeration(input: TokenStream) -> TokenStream {
    derive(input, rex_decl::Derive::Enum)
}

/// A union: an enum whose variants carry nothing, one value, or named values (a record named after the variant).
#[proc_macro_derive(Union, attributes(rex))]
pub fn union(input: TokenStream) -> TokenStream {
    derive(input, rex_decl::Derive::Union)
}
