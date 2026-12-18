//! Rex's macros: `#[rex::module]`, a module declared on a Rust trait or inherent impl, and the derives of the types it uses
//! (`rex::Record`, `rex::Enum`, `rex::Union`). Declarations are read by `rex-decl`, the one reader `rex-codegen` uses
//! too, and what is wrong with one is a compile error at the line that says it.
//!
//! The trait becomes the module's caller API and mock (`module`); the derives write the codec and canonical text of a
//! type (`derive`).

mod constant;
mod derive;
mod entry;
mod error_codes;
mod fields;
#[cfg(feature = "js")]
mod js;
mod linked;
mod location;
mod module;
mod web_derive;
mod written_out;

use proc_macro::TokenStream;

#[proc_macro_attribute]
pub fn constant(args: TokenStream, item: TokenStream) -> TokenStream {
    entry::constant(args, item)
}

#[proc_macro_attribute]
pub fn module(args: TokenStream, item: TokenStream) -> TokenStream {
    entry::attribute(args, item)
}

/// A record: a struct with named fields, crossing as Expo's record.
#[proc_macro_derive(Record, attributes(rex))]
pub fn derive_record(input: TokenStream) -> TokenStream {
    entry::derive(input, rex_decl::Derive::Record)
}

/// Shorthand for `#[derive(rex::Record)]`.
#[proc_macro_attribute]
pub fn record(args: TokenStream, item: TokenStream) -> TokenStream {
    syn::parse_macro_input!(args as syn::parse::Nothing);
    let item = proc_macro2::TokenStream::from(item);
    quote::quote!(#[derive(::rex::Record)] #item).into()
}

/// An enum of unit variants, crossing by the variant's name in camel case.
#[proc_macro_derive(Enum, attributes(rex))]
pub fn enumeration(input: TokenStream) -> TokenStream {
    entry::derive(input, rex_decl::Derive::Enum)
}

/// A union: an enum whose variants carry nothing, one value, or named values (a record named after the variant).
#[proc_macro_derive(Union, attributes(rex))]
pub fn union(input: TokenStream) -> TokenStream {
    entry::derive(input, rex_decl::Derive::Union)
}

/// Declared codes and messages for a Rust module's fallible functions.
#[proc_macro_derive(ErrorCodes, attributes(rex))]
pub fn error_codes(input: TokenStream) -> TokenStream {
    entry::error_codes(input)
}

#[proc_macro_attribute]
pub fn object(args: TokenStream, item: TokenStream) -> TokenStream {
    entry::object(args, item)
}

#[proc_macro_attribute]
pub fn listener(args: TokenStream, item: TokenStream) -> TokenStream {
    entry::listener(args, item)
}

/// A service: a trait one crate declares and another implements, which Rust calls with `rex::service::<dyn Trait>()`.
#[proc_macro_attribute]
pub fn service(args: TokenStream, item: TokenStream) -> TokenStream {
    linked::service(args, item)
}

/// A service's provider: the `impl Service for Type` the link crate constructs (`Default`) and installs.
#[proc_macro_attribute]
pub fn provide(args: TokenStream, item: TokenStream) -> TokenStream {
    linked::provide(args, item)
}

/// A start hook: a public function the link crate calls once per process, after the crates it depends on start.
#[proc_macro_attribute]
pub fn start(args: TokenStream, item: TokenStream) -> TokenStream {
    linked::start(args, item)
}
