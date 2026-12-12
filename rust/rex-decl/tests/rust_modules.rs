use rex_decl::codes;
use rex_decl::rust_module::{rust_function_text, rust_module_fingerprint, rust_module_text};
use rex_decl::{read_file, tagged_case_fields, RustType, TypeRef};

#[test]
fn finds_both_module_kinds_and_keeps_the_impl_signatures() {
    let source = r#"
        use settings::Options;
        #[rex::module(swift = "Platform")]
        pub trait Platform { fn available(&self) -> bool; }

        /// The Rust registry.
        #[rex::module(name = "Registry")]
        impl Store {
            /// Updates a value.
            pub fn update_item(
                /// The old name.
                old_name: &str, values: &[u8], count: u64, options: Options, extra: Option<&Options>,
            ) -> Result<Option<Vec<u8>>, RenameError> { todo!() }
            pub fn available() -> bool { true }
            async fn helper(&self) {}
            pub(crate) fn internal(&self) {}
        }
    "#;
    let declarations = read_file(source).unwrap();
    assert_eq!(declarations.modules[0].name, "Platform");
    let module = &declarations.rust_modules[0];
    assert_eq!(module.name, "Store");
    assert_eq!(module.js_name, "Registry");
    assert_eq!(module.doc.as_deref(), Some("The Rust registry."));
    assert_eq!(declarations.rust_module_imports["Store"]["Options"], "settings");
    assert_eq!(module.functions.len(), 2);
    let function = &module.functions[0];
    assert_eq!(function.js_name, "updateItem");
    assert_eq!(function.doc.as_deref(), Some("Updates a value."));
    assert_eq!(function.parameters[0].doc.as_deref(), Some("The old name."));
    assert!(matches!(function.parameters[0].rust_ty, syn::Type::Reference(_)));
    assert_eq!(function.parameters[1].ty, TypeRef::Bytes);
    assert_eq!(function.parameters[2].ty, TypeRef::Scalar("u64"));
    assert_eq!(function.parameters[3].ty, TypeRef::Named("Options".into()));
    assert_eq!(function.returns, TypeRef::Optional(Box::new(TypeRef::Bytes)));
    assert_eq!(function.min_arity(), 4);
    let signature =
        "updateItem(oldName:string,values:bytes,count:u64,options:Options,extra:Options?)->bytes? throws RenameError";
    assert_eq!(rust_function_text(function), signature);
    assert_eq!(rust_module_text(module), format!("rust Registry{{available()->bool;{signature}}}"));
    let mut reversed = module.clone();
    reversed.functions.reverse();
    assert_eq!(rust_module_fingerprint(module), rust_module_fingerprint(&reversed));
    reversed.functions.last_mut().unwrap().parameters.pop();
    assert_ne!(rust_module_fingerprint(module), rust_module_fingerprint(&reversed));
    assert!(function.span.start().line > module.span.start().line);
}

#[test]
fn unsupported_signatures_name_the_export_and_the_fix() {
    for (signature, code, detail) in [
        ("fn run(&self)", codes::RUST_FUNCTION, "self receivers are not supported yet"),
        ("async fn run()", codes::RUST_FUNCTION, "async functions are not supported yet"),
        ("fn run<T>(value: T)", codes::RUST_FUNCTION, "never generic"),
        ("fn run(value: impl Copy)", codes::RUST_FUNCTION, "impl Trait"),
        ("fn run() -> impl Copy", codes::RUST_FUNCTION, "impl Trait"),
        ("unsafe fn run()", codes::RUST_FUNCTION, "must be safe"),
        ("fn run() -> rex::Result<bool>", codes::RUST_RESULT, "both its value and error types"),
        ("fn run(value: &mut String)", codes::BORROWING, "never `&mut`"),
    ] {
        let source = format!("#[rex::module] impl Store {{ pub {signature} {{ todo!() }} }}");
        let error = read_file(&source).err().unwrap();
        assert_eq!(error.code, code, "{error}");
        assert_eq!(error.place.as_deref(), Some("Store::run"));
        assert!(error.message.contains(detail) && error.help.is_some(), "{error}");
    }
    let error = read_file("#[rex::module] impl Store { #[cfg(test)] pub fn run() {} }").err().unwrap();
    assert_eq!(error.code, codes::CONDITIONAL);
    assert!(error.help.unwrap().contains("body"));
    let error = read_file("#[rex::module] impl<T> Store<T> { pub fn run() {} }").err().unwrap();
    assert_eq!(error.code, codes::RUST_MODULE);
    let error = read_file("#[rex::module] impl Store { pub fn run_fast() {} pub fn runFast() {} }").err().unwrap();
    assert_eq!(error.code, codes::DUPLICATE_MEMBER);
}

#[test]
fn tagged_cases_merge_record_fields_and_validate_the_discriminator() {
    let source = r#"
        #[derive(rex::Record)]
        pub struct Payload { pub type_name: String }

        #[derive(rex::Union)]
        #[rex(tag = "typeName")]
        pub enum State { Idle, Flattened(Payload), Anonymous(i32), Named { total: u32 } }

        #[derive(rex::Union)]
        #[rex(tag = "state")]
        pub enum Fixed { Flattened(Payload) }
    "#;
    let declarations = read_file(source).unwrap();
    let find = |name: &str| declarations.find(name);
    let RustType::Union { cases, .. } = declarations.find("State").unwrap() else { panic!("expected a union") };
    let tag = &declarations.union_tags["State"];
    assert_eq!(tag.name, "typeName");
    assert!(tagged_case_fields("State", &cases[0], tag, &find).unwrap().is_empty());
    let error = tagged_case_fields("State", &cases[1], tag, &find).unwrap_err();
    assert_eq!(error.code, codes::TAGGED_CASE);
    assert_eq!(error.place.as_deref(), Some("State::Flattened.type_name"));
    assert!(error.help.unwrap().contains("rex(tag"));
    let error = tagged_case_fields("State", &cases[2], tag, &find).unwrap_err();
    assert!(error.help.unwrap().contains("Anonymous { value: T }"));
    assert_eq!(tagged_case_fields("State", &cases[3], tag, &find).unwrap()[0].0, "total");
    let RustType::Union { cases, .. } = declarations.find("Fixed").unwrap() else { panic!("expected a union") };
    assert_eq!(
        tagged_case_fields("Fixed", &cases[0], &declarations.union_tags["Fixed"], &find).unwrap()[0].0,
        "type_name"
    );

    let error = read_file("#[derive(rex::Union)] #[rex(tag = \"\")] enum Empty { One }").err().unwrap();
    assert_eq!(error.code, codes::UNION_TAG);
    assert!(error.help.is_some());
}

#[test]
fn declared_error_variants_have_codes_and_messages() {
    let declarations = read_file(
        r#"
        #[derive(rex::ErrorCodes)]
        pub enum RenameError {
            /// The source was missing.
            #[rex(code = "ERR_MISSING")]
            Missing,
            #[rex(code = "ERR_LOCKED", message = "The source is locked.")]
            Locked,
        }
    "#,
    )
    .unwrap();
    let errors = &declarations.error_codes[0];
    assert_eq!(errors.name, "RenameError");
    assert_eq!(errors.variants[0].message, "The source was missing.");
    assert_eq!(errors.variants[1].message, "The source is locked.");
    assert_eq!(errors.variants[1].code, "ERR_LOCKED");

    let error = read_file("#[derive(rex::ErrorCodes)] enum Missing { Code }").err().unwrap();
    assert_eq!(error.code, codes::ERROR_CODES);
    assert_eq!(error.place.as_deref(), Some("Missing::Code"));
    assert!(error.help.is_some());
}
