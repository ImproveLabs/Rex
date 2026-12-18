/// `REXC0106`: the generator reads source files, so it cannot see a declaration another macro produced. A token a
/// proc macro made has the span of that macro's call, whose source text is the call, not the token; so the keyword
/// and the name of a declaration written out read as themselves. A span with no source text (an IDE's expansion)
/// tells nothing and passes, and so does a `macro_rules!` template, whose tokens are text in the file that defines it.
/// `texts` are the source text of the name's and the keyword's spans, each with the text it should be.
pub(super) fn written_out(name: &syn::Ident, texts: [(Option<String>, String); 2]) -> Result<(), rexc_decl::Diagnostic> {
    let produced = texts.iter().any(|(source, text)| source.as_ref().is_some_and(|source| source != text));
    if !produced {
        return Ok(());
    }
    Err(rexc_decl::Diagnostic::new(
        rexc_decl::codes::MACRO_EXPANSION,
        name.span(),
        "another macro produced this declaration, and `rexc-codegen` reads source files, so it cannot see it",
    )
    .within(syn::ext::IdentExt::unraw(name).to_string())
    .help("write the declaration out in a source file of the crate, with `#[rexc::module]` or the Rexc derive on it"))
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
        assert_eq!(error.code, "REXC0106");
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
