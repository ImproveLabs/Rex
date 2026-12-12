//! Rex's macros: `#[rex::module]`, a module declared as a Rust trait, and the derives of the types it uses
//! (`rex::Record`, `rex::Enum`, `rex::Union`). Declarations are read by `rex-decl`, the one reader `rex-codegen` uses
//! too, and what is wrong with one is a compile error at the line that says it.
//!
//! The trait becomes the module's caller API and mock (`module`); the derives write the codec and canonical text of a
//! type (`derive`).

mod derive;
mod module;

use proc_macro::TokenStream;

#[proc_macro_attribute]
pub fn module(args: TokenStream, item: TokenStream) -> TokenStream {
    match expand(args.into(), item.into()) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}

fn expand(args: proc_macro2::TokenStream, item: proc_macro2::TokenStream) -> syn::Result<proc_macro2::TokenStream> {
    let item: syn::ItemTrait = syn::parse2(item)?;
    let args = rex_decl::read_args(args).map_err(|d| d.to_syn())?;
    let decl = rex_decl::read_module(&item, &args).map_err(|d| d.to_syn())?;
    Ok(module::expand(&item, &decl))
}

fn derive(input: TokenStream, kind: rex_decl::Derive) -> TokenStream {
    let input: syn::DeriveInput = match syn::parse(input) {
        Ok(input) => input,
        Err(error) => return error.to_compile_error().into(),
    };
    match derive::expand(&input, kind) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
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
