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
    let texts = [
        (item.ident.span().source_text(), item.ident.to_string()),
        (item.trait_token.span.source_text(), "trait".into()),
    ];
    written_out(&item.ident, texts).map_err(|d| d.to_syn())?;
    let args = rex_decl::read_args(args).map_err(|d| d.to_syn())?;
    let decl = rex_decl::read_module(&item, &args).map_err(|d| d.to_syn())?;
    Ok(module::expand(&item, &decl))
}

fn derive(input: TokenStream, kind: rex_decl::Derive) -> TokenStream {
    let input: syn::DeriveInput = match syn::parse(input) {
        Ok(input) => input,
        Err(error) => return error.to_compile_error().into(),
    };
    let keyword = match &input.data {
        syn::Data::Struct(data) => (data.struct_token.span, "struct"),
        syn::Data::Enum(data) => (data.enum_token.span, "enum"),
        syn::Data::Union(data) => (data.union_token.span, "union"),
    };
    let texts =
        [(input.ident.span().source_text(), input.ident.to_string()), (keyword.0.source_text(), keyword.1.into())];
    if let Err(error) = written_out(&input.ident, texts) {
        return error.to_syn().to_compile_error().into();
    }
    match derive::expand(&input, kind) {
        Ok(tokens) => tokens.into(),
        Err(error) => error.to_compile_error().into(),
    }
}

/// `REX0106`: the generator reads source files, so it cannot see a declaration another macro produced. A token a
/// proc macro made has the span of that macro's call, whose source text is the call, not the token; so the keyword
/// and the name of a declaration written out read as themselves. A span with no source text (an IDE's expansion)
/// tells nothing and passes, and so does a `macro_rules!` template, whose tokens are text in the file that defines it.
/// `texts` are the source text of the name's and the keyword's spans, each with the text it should be.
fn written_out(name: &syn::Ident, texts: [(Option<String>, String); 2]) -> Result<(), rex_decl::Diagnostic> {
    let produced = texts.iter().any(|(source, text)| source.as_ref().is_some_and(|source| source != text));
    if !produced {
        return Ok(());
    }
    Err(rex_decl::Diagnostic::new(
        rex_decl::codes::MACRO_EXPANSION,
        name.span(),
        "another macro produced this declaration, and `rex-codegen` reads source files, so it cannot see it",
    )
    .within(syn::ext::IdentExt::unraw(name).to_string())
    .help("write the declaration out in a source file of the crate, with `#[rex::module]` or the Rex derive on it"))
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

#[cfg(test)]
mod tests {
    use super::written_out;

    fn door() -> syn::ItemTrait {
        syn::parse_str("pub trait Door { fn open(&self); }").unwrap()
    }

    #[test]
    fn a_declaration_another_macro_produced_is_refused() {
        let item = door();
        let call = Some("make_door!(Door)".to_string());
        let error = written_out(&item.ident, [(call.clone(), "Door".into()), (call, "trait".into())]).unwrap_err();
        assert_eq!(error.code, "REX0106");
        assert_eq!(error.place.as_deref(), Some("Door"));
        assert!(error.text().contains("= help: write the declaration out in a source file"), "{}", error.text());
    }

    #[test]
    fn a_declaration_written_out_or_with_no_source_text_passes() {
        let item = door();
        let written = [(Some("Door".into()), "Door".into()), (Some("trait".into()), "trait".into())];
        assert!(written_out(&item.ident, written).is_ok());
        assert!(written_out(&item.ident, [(None, "Door".into()), (None, "trait".into())]).is_ok());
    }
}
